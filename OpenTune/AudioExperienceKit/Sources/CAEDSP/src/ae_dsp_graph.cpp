#include "ae_dsp_graph.h"
#include "ae_dynamics.h"
#include "ae_convolver.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <vector>

namespace {

struct NodeConfig {
    int id = 0;
    ae_node_type type = AE_NODE_GAIN;
    std::string name;
    double gainDB = 0;
    ae_filter_type filterType = AE_FILTER_PEAKING;
    double frequency = 1000;
    double filterGainDB = 0;
    double q = 0.707;
    double slope = 12;
    int filterOrder = 2;
    double limiterCeiling = -1;
    double limiterLookahead = 3;
    double limiterRelease = 120;
    double compressorThreshold = -18;
    double compressorRatio = 4;
    double compressorAttack = 10;
    double compressorRelease = 120;
    double compressorKnee = 6;
    double compressorMakeup = 0;
    std::vector<double> impulse;
    double delayMs = 0;
    bool bypassed = false;
};

struct EdgeConfig {
    int from = -1;
    int to = -2;
};

struct GraphState {
    int channels = 2;
    double fs = 48000;
    int maxFrames = 256;
    std::vector<NodeConfig> nodes;
    std::vector<EdgeConfig> edges;
    std::atomic<bool> compiled{false};
    std::atomic<int> latency{0};
};

struct RuntimeNode {
    NodeConfig config;
    int index = 0;
    std::vector<std::vector<double>> input;
    std::vector<std::vector<double>> output;
    std::vector<ae_biquad_cascade *> cascades;
    ae_limiter *limiter = nullptr;
    ae_compressor *compressor = nullptr;
    std::vector<ae_convolver *> convolvers;
    std::vector<std::vector<double>> delayLines;
    int delayWrite = 0;
    int delaySamples = 0;
    double currentGain = 1;
    double targetGain = 1;
    double smoothingCoefficient = 0.999;
    double bypassMix = 1;
    std::vector<const double *> inputPointers;
    std::vector<double *> outputPointers;
    std::vector<double> paddedInput;
    std::vector<double> paddedOutput;

    ~RuntimeNode() {
        for (auto *cascade : cascades) { ae_biquad_cascade_destroy(cascade); }
        for (auto *convolver : convolvers) { ae_convolver_destroy(convolver); }
        ae_limiter_destroy(limiter);
        ae_compressor_destroy(compressor);
    }
};

struct RuntimeEdge {
    int from = -1;
    int to = -2;
    int delaySamples = 0;
    int writeIndex = 0;
    std::vector<std::vector<double>> delay;
};

struct Plan {
    int channels = 2;
    int frames = 256;
    int latency = 0;
    std::vector<RuntimeNode> nodes;
    std::vector<RuntimeEdge> edges;
    std::vector<int> order;
    std::vector<size_t> inputEdges;
    std::vector<size_t> outputEdges;
    std::vector<std::vector<double>> outputBuffer;
};

int ownLatency(const NodeConfig &config, const RuntimeNode &runtime) {
    switch (config.type) {
    case AE_NODE_LIMITER:
        return ae_limiter_latency_samples(runtime.limiter);
    default:
        return 0;
    }
}

int nextPowerOfTwo(int value) {
    int size = 64;
    while (size < value && size < 8192) { size <<= 1; }
    return size;
}

bool buildRuntimeNode(RuntimeNode &runtime, const GraphState &state) {
    const NodeConfig &config = runtime.config;
    const int channels = state.channels;
    const int frames = state.maxFrames;
    runtime.input.assign(static_cast<size_t>(channels), std::vector<double>(static_cast<size_t>(frames), 0.0));
    runtime.output.assign(static_cast<size_t>(channels), std::vector<double>(static_cast<size_t>(frames), 0.0));
    runtime.inputPointers.assign(static_cast<size_t>(channels), nullptr);
    runtime.outputPointers.assign(static_cast<size_t>(channels), nullptr);
    runtime.currentGain = std::pow(10.0, config.gainDB / 20.0);
    runtime.targetGain = runtime.currentGain;
    const double smoothingSeconds = 0.02;
    runtime.smoothingCoefficient = std::exp(-1.0 / (smoothingSeconds * state.fs));

    switch (config.type) {
    case AE_NODE_BIQUAD: {
        for (int channel = 0; channel < channels; ++channel) {
            ae_biquad_cascade *cascade = ae_biquad_cascade_create(32);
            if (cascade == nullptr) { return false; }
            ae_biquad_cascade_design(
                cascade, config.filterType, state.fs, config.frequency,
                config.filterGainDB, config.q, config.slope, config.filterOrder);
            runtime.cascades.push_back(cascade);
        }
        break;
    }
    case AE_NODE_LIMITER: {
        runtime.limiter = ae_limiter_create(
            channels, state.fs, config.limiterCeiling, config.limiterLookahead, config.limiterRelease);
        if (runtime.limiter == nullptr) { return false; }
        break;
    }
    case AE_NODE_COMPRESSOR: {
        runtime.compressor = ae_compressor_create(
            channels, state.fs, config.compressorThreshold, config.compressorRatio,
            config.compressorAttack, config.compressorRelease, config.compressorKnee,
            config.compressorMakeup);
        if (runtime.compressor == nullptr) { return false; }
        break;
    }
    case AE_NODE_CONVOLVER: {
        if (config.impulse.empty()) { break; }
        const int block = nextPowerOfTwo(frames);
        for (int channel = 0; channel < channels; ++channel) {
            ae_convolver *convolver = ae_convolver_create(
                config.impulse.data(), static_cast<int>(config.impulse.size()), block);
            if (convolver == nullptr) { return false; }
            runtime.convolvers.push_back(convolver);
        }
        runtime.paddedInput.assign(static_cast<size_t>(block), 0.0);
        runtime.paddedOutput.assign(static_cast<size_t>(block), 0.0);
        break;
    }
    case AE_NODE_DELAY: {
        runtime.delaySamples = std::max(0, static_cast<int>(std::lround(config.delayMs * state.fs * 0.001)));
        if (runtime.delaySamples > 0) {
            runtime.delayLines.assign(
                static_cast<size_t>(channels),
                std::vector<double>(static_cast<size_t>(runtime.delaySamples), 0.0));
        }
        break;
    }
    case AE_NODE_GAIN:
        break;
    }
    return true;
}

void processNode(RuntimeNode &runtime, const GraphState &state, int frames) {
    const int channels = state.channels;
    const NodeConfig &config = runtime.config;
    switch (config.type) {
    case AE_NODE_GAIN: {
        for (int frame = 0; frame < frames; ++frame) {
            runtime.currentGain = runtime.smoothingCoefficient * runtime.currentGain
                + (1.0 - runtime.smoothingCoefficient) * runtime.targetGain;
            const double gain = runtime.currentGain;
            for (int channel = 0; channel < channels; ++channel) {
                runtime.output[static_cast<size_t>(channel)][static_cast<size_t>(frame)] =
                    runtime.input[static_cast<size_t>(channel)][static_cast<size_t>(frame)] * gain;
            }
        }
        return;
    }
    case AE_NODE_BIQUAD: {
        for (int channel = 0; channel < channels && channel < static_cast<int>(runtime.cascades.size()); ++channel) {
            ae_biquad_cascade_process(
                runtime.cascades[static_cast<size_t>(channel)],
                runtime.input[static_cast<size_t>(channel)].data(),
                runtime.output[static_cast<size_t>(channel)].data(),
                frames);
        }
        return;
    }
    case AE_NODE_LIMITER: {
        for (int channel = 0; channel < channels; ++channel) {
            runtime.inputPointers[static_cast<size_t>(channel)] = runtime.input[static_cast<size_t>(channel)].data();
            runtime.outputPointers[static_cast<size_t>(channel)] = runtime.output[static_cast<size_t>(channel)].data();
        }
        ae_limiter_process(runtime.limiter, runtime.inputPointers.data(), runtime.outputPointers.data(), frames);
        return;
    }
    case AE_NODE_COMPRESSOR: {
        for (int channel = 0; channel < channels; ++channel) {
            runtime.inputPointers[static_cast<size_t>(channel)] = runtime.input[static_cast<size_t>(channel)].data();
            runtime.outputPointers[static_cast<size_t>(channel)] = runtime.output[static_cast<size_t>(channel)].data();
        }
        ae_compressor_process(runtime.compressor, runtime.inputPointers.data(), runtime.outputPointers.data(), frames);
        return;
    }
    case AE_NODE_CONVOLVER: {
        if (runtime.convolvers.empty()) {
            for (int channel = 0; channel < channels; ++channel) {
                std::memcpy(runtime.output[static_cast<size_t>(channel)].data(),
                            runtime.input[static_cast<size_t>(channel)].data(),
                            sizeof(double) * static_cast<size_t>(frames));
            }
            return;
        }
        const int block = nextPowerOfTwo(state.maxFrames);
        for (int channel = 0; channel < channels && channel < static_cast<int>(runtime.convolvers.size()); ++channel) {
            std::fill(runtime.paddedInput.begin(), runtime.paddedInput.end(), 0.0);
            std::memcpy(runtime.paddedInput.data(), runtime.input[static_cast<size_t>(channel)].data(),
                        sizeof(double) * static_cast<size_t>(frames));
            ae_convolver_process(runtime.convolvers[static_cast<size_t>(channel)],
                                 runtime.paddedInput.data(), runtime.paddedOutput.data(), block);
            std::memcpy(runtime.output[static_cast<size_t>(channel)].data(), runtime.paddedOutput.data(),
                        sizeof(double) * static_cast<size_t>(frames));
        }
        return;
    }
    case AE_NODE_DELAY: {
        if (runtime.delaySamples <= 0) {
            for (int channel = 0; channel < channels; ++channel) {
                std::memcpy(runtime.output[static_cast<size_t>(channel)].data(),
                            runtime.input[static_cast<size_t>(channel)].data(),
                            sizeof(double) * static_cast<size_t>(frames));
            }
            return;
        }
        for (int frame = 0; frame < frames; ++frame) {
            for (int channel = 0; channel < channels; ++channel) {
                auto &line = runtime.delayLines[static_cast<size_t>(channel)];
                const double value = line[static_cast<size_t>(runtime.delayWrite)];
                line[static_cast<size_t>(runtime.delayWrite)] =
                    runtime.input[static_cast<size_t>(channel)][static_cast<size_t>(frame)];
                runtime.output[static_cast<size_t>(channel)][static_cast<size_t>(frame)] = value;
            }
            runtime.delayWrite = (runtime.delayWrite + 1) % runtime.delaySamples;
        }
        return;
    }
    }
}

void applyBypassCrossfade(RuntimeNode &runtime, int frames) {
    const int channels = static_cast<int>(runtime.input.size());
    const bool targetProcessed = !runtime.config.bypassed;
    const double target = targetProcessed ? 1.0 : 0.0;
    for (int frame = 0; frame < frames; ++frame) {
        if (runtime.bypassMix < target) {
            runtime.bypassMix = std::min(target, runtime.bypassMix + 1.0 / 64.0);
        } else if (runtime.bypassMix > target) {
            runtime.bypassMix = std::max(target, runtime.bypassMix - 1.0 / 64.0);
        }
        const double dry = 1.0 - runtime.bypassMix;
        for (int channel = 0; channel < channels; ++channel) {
            const double processed = runtime.output[static_cast<size_t>(channel)][static_cast<size_t>(frame)];
            const double input = runtime.input[static_cast<size_t>(channel)][static_cast<size_t>(frame)];
            runtime.output[static_cast<size_t>(channel)][static_cast<size_t>(frame)] =
                processed * runtime.bypassMix + input * dry;
        }
    }
}

void addWithDelay(
    const std::vector<std::vector<double>> &source,
    std::vector<std::vector<double>> &destination,
    RuntimeEdge &edge,
    int channels,
    int frames
) {
    if (edge.delaySamples <= 0) {
        for (int channel = 0; channel < channels; ++channel) {
            auto &target = destination[static_cast<size_t>(channel)];
            const auto &input = source[static_cast<size_t>(channel)];
            for (int frame = 0; frame < frames; ++frame) {
                target[static_cast<size_t>(frame)] += input[static_cast<size_t>(frame)];
            }
        }
        return;
    }
    for (int frame = 0; frame < frames; ++frame) {
        for (int channel = 0; channel < channels; ++channel) {
            auto &line = edge.delay[static_cast<size_t>(channel)];
            const double value = line[static_cast<size_t>(edge.writeIndex)];
            line[static_cast<size_t>(edge.writeIndex)] = source[static_cast<size_t>(channel)][static_cast<size_t>(frame)];
            destination[static_cast<size_t>(channel)][static_cast<size_t>(frame)] += value;
        }
        edge.writeIndex = (edge.writeIndex + 1) % edge.delaySamples;
    }
}

} // namespace

struct ae_dsp_graph {
    GraphState state;
    std::atomic<Plan *> published{nullptr};
    std::vector<Plan *> retired;
};

ae_dsp_graph *ae_graph_create(int channels, double fs, int maximum_block_frames) {
    if (channels < 1 || channels > 16 || !(fs >= 8000.0 && fs <= 192000.0)) { return nullptr; }
    if (maximum_block_frames < 16 || maximum_block_frames > 8192) { return nullptr; }
    auto *graph = new (std::nothrow) ae_dsp_graph();
    if (graph == nullptr) { return nullptr; }
    graph->state.channels = channels;
    graph->state.fs = fs;
    graph->state.maxFrames = maximum_block_frames;
    return graph;
}

void ae_graph_destroy(ae_dsp_graph *graph) {
    if (graph == nullptr) { return; }
    for (Plan *plan : graph->retired) { delete plan; }
    delete graph->published.exchange(nullptr);
    delete graph;
}

int ae_graph_add_node(ae_dsp_graph *graph, ae_node_type type, const char *name) {
    if (graph == nullptr || static_cast<int>(graph->state.nodes.size()) >= 64) { return -1; }
    NodeConfig config;
    config.id = static_cast<int>(graph->state.nodes.size());
    config.type = type;
    config.name = name != nullptr ? name : "";
    graph->state.nodes.push_back(config);
    return config.id;
}

int ae_graph_node_count(const ae_dsp_graph *graph) {
    return graph == nullptr ? 0 : static_cast<int>(graph->state.nodes.size());
}

static NodeConfig *configFor(ae_dsp_graph *graph, int node) {
    if (graph == nullptr || node < 0 || node >= static_cast<int>(graph->state.nodes.size())) { return nullptr; }
    return &graph->state.nodes[static_cast<size_t>(node)];
}

void ae_graph_set_gain(ae_dsp_graph *graph, int node, double gain_db) {
    if (NodeConfig *config = configFor(graph, node)) { config->gainDB = gain_db; }
}

void ae_graph_set_biquad(
    ae_dsp_graph *graph, int node, ae_filter_type type, double frequency,
    double gain_db, double q, int order
) {
    if (NodeConfig *config = configFor(graph, node)) {
        config->filterType = type;
        config->frequency = frequency;
        config->filterGainDB = gain_db;
        config->q = q;
        config->filterOrder = order;
    }
}

void ae_graph_set_limiter(
    ae_dsp_graph *graph, int node, double ceiling_dbtp, double lookahead_ms, double release_ms
) {
    if (NodeConfig *config = configFor(graph, node)) {
        config->limiterCeiling = ceiling_dbtp;
        config->limiterLookahead = lookahead_ms;
        config->limiterRelease = release_ms;
    }
}

void ae_graph_set_compressor(
    ae_dsp_graph *graph, int node, double threshold_db, double ratio,
    double attack_ms, double release_ms, double knee_db, double makeup_db
) {
    if (NodeConfig *config = configFor(graph, node)) {
        config->compressorThreshold = threshold_db;
        config->compressorRatio = ratio;
        config->compressorAttack = attack_ms;
        config->compressorRelease = release_ms;
        config->compressorKnee = knee_db;
        config->compressorMakeup = makeup_db;
    }
}

int ae_graph_set_convolver(ae_dsp_graph *graph, int node, const double *impulse, int impulse_length) {
    NodeConfig *config = configFor(graph, node);
    if (config == nullptr || impulse == nullptr || impulse_length <= 0) { return -1; }
    config->impulse.assign(impulse, impulse + impulse_length);
    return 0;
}

void ae_graph_set_delay(ae_dsp_graph *graph, int node, double delay_ms) {
    if (NodeConfig *config = configFor(graph, node)) { config->delayMs = delay_ms; }
}

int ae_graph_connect(ae_dsp_graph *graph, int from, int to) {
    if (graph == nullptr) { return -1; }
    const int nodeCount = static_cast<int>(graph->state.nodes.size());
    if (from != AE_GRAPH_INPUT && (from < 0 || from >= nodeCount)) { return -1; }
    if (to != AE_GRAPH_OUTPUT && (to < 0 || to >= nodeCount)) { return -1; }
    graph->state.edges.push_back(EdgeConfig{from, to});
    return 0;
}

void ae_graph_set_bypass(ae_dsp_graph *graph, int node, int bypassed) {
    if (NodeConfig *config = configFor(graph, node)) {
        config->bypassed = bypassed != 0;
        if (Plan *plan = graph->published.load(std::memory_order_acquire)) {
            if (node < static_cast<int>(plan->nodes.size())) {
                plan->nodes[static_cast<size_t>(node)].config.bypassed = config->bypassed;
            }
        }
    }
}

int ae_graph_compile(ae_dsp_graph *graph) {
    if (graph == nullptr) { return -1; }
    GraphState &state = graph->state;
    const int nodeCount = static_cast<int>(state.nodes.size());
    auto *plan = new (std::nothrow) Plan();
    if (plan == nullptr) { return -1; }
    plan->channels = state.channels;
    plan->frames = state.maxFrames;
    plan->outputBuffer.assign(
        static_cast<size_t>(state.channels), std::vector<double>(static_cast<size_t>(state.maxFrames), 0.0));
    plan->nodes.resize(static_cast<size_t>(nodeCount));
    for (int index = 0; index < nodeCount; ++index) {
        plan->nodes[static_cast<size_t>(index)].config = state.nodes[static_cast<size_t>(index)];
        plan->nodes[static_cast<size_t>(index)].index = index;
        if (!buildRuntimeNode(plan->nodes[static_cast<size_t>(index)], state)) {
            delete plan;
            return -1;
        }
    }

    // Topological order over nodes (edges to OUTPUT do not affect indegree).
    std::vector<int> indegree(static_cast<size_t>(nodeCount), 0);
    std::vector<std::vector<int>> outgoing(static_cast<size_t>(nodeCount));
    for (const EdgeConfig &edge : state.edges) {
        if (edge.to == AE_GRAPH_OUTPUT) { continue; }
        if (edge.from == AE_GRAPH_INPUT) {
            // The graph input is a source; it does not create a dependency.
            continue;
        }
        ++indegree[static_cast<size_t>(edge.to)];
        outgoing[static_cast<size_t>(edge.from)].push_back(edge.to);
    }
    std::vector<int> queue;
    for (int index = 0; index < nodeCount; ++index) {
        if (indegree[static_cast<size_t>(index)] == 0) { queue.push_back(index); }
    }
    std::vector<int> order;
    while (!queue.empty()) {
        const int node = queue.back();
        queue.pop_back();
        order.push_back(node);
        for (int next : outgoing[static_cast<size_t>(node)]) {
            --indegree[static_cast<size_t>(next)];
            if (indegree[static_cast<size_t>(next)] == 0) { queue.push_back(next); }
        }
    }
    if (static_cast<int>(order.size()) != nodeCount) { delete plan; return -1; }
    plan->order = order;

    // Arrival latency and per-edge PDC delays.
    std::vector<int> arrival(static_cast<size_t>(nodeCount), 0);
    for (int index : order) {
        int maximumArrival = 0;
        for (const EdgeConfig &edge : state.edges) {
            if (edge.to != index) { continue; }
            const int sourceLatency = edge.from == AE_GRAPH_INPUT ? 0 : arrival[static_cast<size_t>(edge.from)];
            maximumArrival = std::max(maximumArrival, sourceLatency);
        }
        RuntimeNode &runtime = plan->nodes[static_cast<size_t>(index)];
        const int nodeLatency = ownLatency(runtime.config, runtime);
        arrival[static_cast<size_t>(index)] = maximumArrival + nodeLatency;
        for (const EdgeConfig &edge : state.edges) {
            if (edge.to != index) { continue; }
            const int sourceLatency = edge.from == AE_GRAPH_INPUT ? 0 : arrival[static_cast<size_t>(edge.from)];
            const int delay = std::max(0, maximumArrival - sourceLatency);
            plan->edges.push_back(RuntimeEdge{edge.from, edge.to, delay, 0, {}});
        }
    }
    int totalLatency = 0;
    for (const EdgeConfig &edge : state.edges) {
        if (edge.to != AE_GRAPH_OUTPUT) { continue; }
        const int sourceLatency = edge.from == AE_GRAPH_INPUT ? 0 : arrival[static_cast<size_t>(edge.from)];
        totalLatency = std::max(totalLatency, sourceLatency);
    }
    for (const EdgeConfig &edge : state.edges) {
        if (edge.to != AE_GRAPH_OUTPUT) { continue; }
        const int sourceLatency = edge.from == AE_GRAPH_INPUT ? 0 : arrival[static_cast<size_t>(edge.from)];
        const int delay = std::max(0, totalLatency - sourceLatency);
        plan->edges.push_back(RuntimeEdge{edge.from, AE_GRAPH_OUTPUT, delay, 0, {}});
    }
    for (auto &edge : plan->edges) {
        if (edge.delaySamples > 0) {
            edge.delay.assign(
                static_cast<size_t>(state.channels),
                std::vector<double>(static_cast<size_t>(edge.delaySamples), 0.0));
        }
        if (edge.to == AE_GRAPH_OUTPUT) { plan->outputEdges.push_back(&edge - plan->edges.data()); }
        if (edge.from == AE_GRAPH_INPUT) { plan->inputEdges.push_back(&edge - plan->edges.data()); }
    }
    plan->latency = totalLatency;

    Plan *previous = graph->published.exchange(plan, std::memory_order_acq_rel);
    if (previous != nullptr) { graph->retired.push_back(previous); }
    state.latency.store(totalLatency, std::memory_order_release);
    state.compiled.store(true, std::memory_order_release);
    return 0;
}

int ae_graph_latency(const ae_dsp_graph *graph) {
    return graph == nullptr ? 0 : graph->state.latency.load(std::memory_order_acquire);
}

void ae_graph_process(
    ae_dsp_graph *graph,
    const double *const *input,
    double *const *output,
    int frames
) {
    if (graph == nullptr || output == nullptr || frames <= 0) { return; }
    Plan *plan = graph->published.load(std::memory_order_acquire);
    if (plan == nullptr || frames > plan->frames) { return; }
    const int channels = plan->channels;

    for (int nodeIndex : plan->order) {
        RuntimeNode &runtime = plan->nodes[static_cast<size_t>(nodeIndex)];
        for (int channel = 0; channel < channels; ++channel) {
            std::fill(runtime.input[static_cast<size_t>(channel)].begin(),
                      runtime.input[static_cast<size_t>(channel)].begin() + frames, 0.0);
        }
        for (const RuntimeEdge &edge : plan->edges) {
            if (edge.to != nodeIndex) { continue; }
            RuntimeEdge &mutableEdge = const_cast<RuntimeEdge &>(edge);
            if (edge.from == AE_GRAPH_INPUT) {
                for (int channel = 0; channel < channels; ++channel) {
                    const double *source = input != nullptr && input[channel] != nullptr ? input[channel] : nullptr;
                    auto &target = runtime.input[static_cast<size_t>(channel)];
                    if (edge.delaySamples <= 0) {
                        for (int frame = 0; frame < frames; ++frame) {
                            target[static_cast<size_t>(frame)] += source != nullptr ? source[frame] : 0.0;
                        }
                    } else {
                        auto &line = mutableEdge.delay[static_cast<size_t>(channel)];
                        for (int frame = 0; frame < frames; ++frame) {
                            const int index = (mutableEdge.writeIndex + frame) % mutableEdge.delaySamples;
                            const double value = line[static_cast<size_t>(index)];
                            line[static_cast<size_t>(index)] = source != nullptr ? source[frame] : 0.0;
                            target[static_cast<size_t>(frame)] += value;
                        }
                    }
                }
                if (edge.delaySamples > 0) {
                    mutableEdge.writeIndex = (mutableEdge.writeIndex + frames) % mutableEdge.delaySamples;
                }
            } else {
                const RuntimeNode &sourceNode = plan->nodes[static_cast<size_t>(edge.from)];
                addWithDelay(sourceNode.output, runtime.input, mutableEdge, channels, frames);
            }
        }
        processNode(runtime, graph->state, frames);
        applyBypassCrossfade(runtime, frames);
    }

    for (int channel = 0; channel < channels; ++channel) {
        std::fill(plan->outputBuffer[static_cast<size_t>(channel)].begin(),
                  plan->outputBuffer[static_cast<size_t>(channel)].begin() + frames, 0.0);
    }
    for (const RuntimeEdge &edge : plan->edges) {
        if (edge.to != AE_GRAPH_OUTPUT) { continue; }
        RuntimeEdge &mutableEdge = const_cast<RuntimeEdge &>(edge);
        if (edge.from == AE_GRAPH_INPUT) {
            for (int channel = 0; channel < channels; ++channel) {
                const double *source = input != nullptr && input[channel] != nullptr ? input[channel] : nullptr;
                auto &target = plan->outputBuffer[static_cast<size_t>(channel)];
                if (edge.delaySamples <= 0) {
                    for (int frame = 0; frame < frames; ++frame) {
                        target[static_cast<size_t>(frame)] += source != nullptr ? source[frame] : 0.0;
                    }
                } else {
                    auto &line = mutableEdge.delay[static_cast<size_t>(channel)];
                    for (int frame = 0; frame < frames; ++frame) {
                        const int index = (mutableEdge.writeIndex + frame) % mutableEdge.delaySamples;
                        const double value = line[static_cast<size_t>(index)];
                        line[static_cast<size_t>(index)] = source != nullptr ? source[frame] : 0.0;
                        target[static_cast<size_t>(frame)] += value;
                    }
                }
            }
            if (edge.delaySamples > 0) {
                mutableEdge.writeIndex = (mutableEdge.writeIndex + frames) % mutableEdge.delaySamples;
            }
        } else {
            const RuntimeNode &sourceNode = plan->nodes[static_cast<size_t>(edge.from)];
            addWithDelay(sourceNode.output, plan->outputBuffer, mutableEdge, channels, frames);
        }
    }
    for (int channel = 0; channel < channels; ++channel) {
        if (output[channel] == nullptr) { continue; }
        std::memcpy(output[channel], plan->outputBuffer[static_cast<size_t>(channel)].data(),
                    sizeof(double) * static_cast<size_t>(frames));
    }
}
