#ifndef AE_DSP_GRAPH_H
#define AE_DSP_GRAPH_H

#include "ae_biquad_zdf.h"

#ifdef __cplusplus
extern "C" {
#endif

#define AE_GRAPH_INPUT (-1)
#define AE_GRAPH_OUTPUT (-2)

typedef int32_t ae_node_type;
#define AE_NODE_GAIN 0
#define AE_NODE_BIQUAD 1
#define AE_NODE_LIMITER 2
#define AE_NODE_COMPRESSOR 3
#define AE_NODE_CONVOLVER 4
#define AE_NODE_DELAY 5

typedef struct ae_dsp_graph ae_dsp_graph;

/// Creates an empty graph. `maximum_block_frames` bounds every `ae_graph_process` call and is used
/// to size all scratch memory at compile time.
ae_dsp_graph *ae_graph_create(int channels, double sample_rate, int maximum_block_frames);
void ae_graph_destroy(ae_dsp_graph *graph);

/// Adds a node and returns its id, or -1.
int ae_graph_add_node(ae_dsp_graph *graph, ae_node_type type, const char *name);
int ae_graph_node_count(const ae_dsp_graph *graph);

void ae_graph_set_gain(ae_dsp_graph *graph, int node, double gain_db);
void ae_graph_set_biquad(
    ae_dsp_graph *graph,
    int node,
    ae_filter_type type,
    double frequency,
    double gain_db,
    double q,
    int order
);
void ae_graph_set_limiter(
    ae_dsp_graph *graph,
    int node,
    double ceiling_dbtp,
    double lookahead_ms,
    double release_ms
);
void ae_graph_set_compressor(
    ae_dsp_graph *graph,
    int node,
    double threshold_db,
    double ratio,
    double attack_ms,
    double release_ms,
    double knee_db,
    double makeup_db
);
int ae_graph_set_convolver(ae_dsp_graph *graph, int node, const double *impulse, int impulse_length);
void ae_graph_set_delay(ae_dsp_graph *graph, int node, double delay_ms);

/// Connects `from` to `to`. Use AE_GRAPH_INPUT and AE_GRAPH_OUTPUT for the graph boundaries.
int ae_graph_connect(ae_dsp_graph *graph, int from, int to);
/// Installs per-node bypass with an equal-power 64-sample crossfade.
void ae_graph_set_bypass(ae_dsp_graph *graph, int node, int bypassed);

/// Compiles the DAG, computes all latencies and inserts PDC delay lines. Returns 0 on success.
int ae_graph_compile(ae_dsp_graph *graph);
/// Total latency of the compiled graph in samples.
int ae_graph_latency(const ae_dsp_graph *graph);
/// Processes planar double buffers. Allocates nothing and takes no locks.
void ae_graph_process(
    ae_dsp_graph *graph,
    const double *const *input,
    double *const *output,
    int frames
);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_DSP_GRAPH_H
