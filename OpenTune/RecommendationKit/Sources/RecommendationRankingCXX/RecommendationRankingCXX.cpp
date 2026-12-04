#include "RecommendationRankingCXX/RecommendationRankingCXX.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <numeric>
#include <unordered_map>
#include <vector>

namespace {

constexpr size_t FeatureCount = RK_FEATURE_COUNT;

bool all_finite(const double *values, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        if (!std::isfinite(values[i])) return false;
    }
    return true;
}

// The base weight profile: taste first (artist > genre), a real liked
// boost, a skip penalty that can outweigh any single affinity term, and
// affinity-independent signals (recency, play, context) as small
// contributors. See rk_default_weights for per-objective adjustments.
const double kGenericWeights[FeatureCount] = {
    /* artist       */ 0.50,
    /* genre        */ 0.25,
    /* album        */ 0.18,
    /* track        */ 0.40,
    /* recency      */ 0.10,
    /* play         */ 0.12,
    /* skip         */ -0.45,
    /* liked        */ 0.30,
    /* downloaded   */ 0.06,
    /* duration     */ 0.05,
    /* seedArtist   */ 0.20,
    /* seedGenre    */ 0.08,
    /* context      */ 0.18,
    /* temporal     */ 0.14,
    /* similarity   */ 0.30,
    /* sequence     */ 0.22,
    /* negative     */ -0.60,
    /* novelty      */ 0.08,
};

double base_score(const double *features, const double *weights, double bias) {
    double score = bias;
    for (size_t i = 0; i < FeatureCount; ++i) score += weights[i] * features[i];
    return score;
}

struct ScoredRow {
    double score;
    size_t row;
};

// Descending score, ascending input index; the single tie-break rule
// shared by every ranking path.
bool ranks_before(const ScoredRow &left, const ScoredRow &right) {
    if (left.score != right.score) return left.score > right.score;
    return left.row < right.row;
}

} // namespace

void rk_default_weights(int32_t objective, double *weights_out, double *bias_out) {
    if (weights_out == nullptr) return;
    std::memcpy(weights_out, kGenericWeights, sizeof(kGenericWeights));
    if (bias_out != nullptr) *bias_out = 0.0;

    switch (objective) {
    case RK_OBJECTIVE_DISCOVERY:
        weights_out[0] = 0.35;   // artist
        weights_out[3] = 0.30;   // track
        weights_out[17] = 0.40;  // novelty
        weights_out[16] = -0.55; // negative evidence
        break;
    case RK_OBJECTIVE_REDISCOVERY:
        weights_out[4] = -0.20;  // recency: older listens win
        weights_out[5] = 0.30;   // play history
        weights_out[3] = 0.50;   // track affinity
        weights_out[7] = 0.35;   // previously liked
        break;
    case RK_OBJECTIVE_QUICK_PICKS:
        weights_out[4] = 0.32;   // recency dominates
        weights_out[3] = 0.45;
        weights_out[17] = 0.0;
        break;
    case RK_OBJECTIVE_DJ:
        weights_out[15] = 0.42;  // sequence
        weights_out[14] = 0.34;  // similarity
        weights_out[12] = 0.20;  // context
        break;
    case RK_OBJECTIVE_SHUFFLE:
        weights_out[14] = 0.32;
        weights_out[0] = 0.45;
        break;
    case RK_OBJECTIVE_SIMILAR:
        weights_out[10] = 0.42;  // seed artist
        weights_out[11] = 0.22;  // seed genre
        weights_out[14] = 0.55;  // similarity
        weights_out[15] = 0.18;
        break;
    case RK_OBJECTIVE_OFFLINE:
        weights_out[8] = 0.90;   // availability first
        weights_out[14] = 0.20;
        break;
    case RK_OBJECTIVE_MOOD:
        weights_out[12] = 0.48;  // context
        weights_out[13] = 0.20;  // temporal
        weights_out[17] = 0.20;
        break;
    case RK_OBJECTIVE_SEARCH:
        weights_out[14] = 0.45;
        weights_out[3] = 0.35;
        weights_out[10] = 0.30;
        break;
    case RK_OBJECTIVE_FOR_YOU:
    default:
        break;
    }
}

RKRankStatus rk_rank_candidates(
    const double *feature_matrix,
    const uint64_t *artist_keys,
    const double *confidence,
    size_t count,
    const double *weights,
    double bias,
    double diversity_weight,
    double *scores_out,
    int32_t *ranked_out,
    size_t ranked_capacity)
{
    if (feature_matrix == nullptr || ranked_out == nullptr) return RK_RANK_ERR_NULL;
    if (count == 0) return RK_RANK_ERR_EMPTY;
    if (ranked_capacity < count) return RK_RANK_ERR_CAPACITY;
    if (count > RK_RANK_MAX_CANDIDATES) return RK_RANK_ERR_TOO_LARGE;
    if (!std::isfinite(bias) || !std::isfinite(diversity_weight) || diversity_weight < 0.0) {
        return RK_RANK_ERR_INVALID;
    }
    if (!all_finite(feature_matrix, count * FeatureCount)) return RK_RANK_ERR_INVALID;
    if (confidence != nullptr && !all_finite(confidence, count)) return RK_RANK_ERR_INVALID;

    double default_weights[FeatureCount];
    const double *active = weights;
    if (active == nullptr) {
        rk_default_weights(RK_OBJECTIVE_FOR_YOU, default_weights, nullptr);
        active = default_weights;
    } else if (!all_finite(active, FeatureCount)) {
        return RK_RANK_ERR_INVALID;
    }

    std::vector<ScoredRow> ranked(count);
    for (size_t i = 0; i < count; ++i) {
        double score = base_score(&feature_matrix[i * FeatureCount], active, bias);
        if (confidence != nullptr) {
            double c = confidence[i];
            if (c < 0.0) c = 0.0;
            if (c > 1.0) c = 1.0;
            score *= 0.25 + 0.75 * c;
        }
        if (!std::isfinite(score)) score = -std::numeric_limits<double>::infinity();
        ranked[i] = ScoredRow{score, i};
        if (scores_out != nullptr) scores_out[i] = score;
    }

    if (diversity_weight <= 0.0 || artist_keys == nullptr) {
        // No diversity term depends on the result order, so one sort is
        // enough — no per-position re-scan.
        std::sort(ranked.begin(), ranked.end(), ranks_before);
        for (size_t position = 0; position < count; ++position) {
            ranked_out[position] = (int32_t)ranked[position].row;
        }
        return RK_RANK_OK;
    }

    // Diversity penalty grows with the number of already ranked artists
    // (and the immediately previous one), so the pass is sequential.
    // Artist counts live in a hash map: O(1) lookup per candidate
    // instead of a linear scan over every distinct artist seen so far.
    std::unordered_map<uint64_t, size_t> artist_repeat;
    artist_repeat.reserve(count);
    bool has_previous_artist = false;
    uint64_t previous_artist = 0;
    std::vector<bool> used(count, false);

    for (size_t position = 0; position < count; ++position) {
        size_t best = 0;
        double best_score = -std::numeric_limits<double>::infinity();
        bool found = false;
        for (size_t i = 0; i < count; ++i) {
            if (used[i]) continue;
            double adjusted = ranked[i].score;
            if (std::isfinite(adjusted)) {
                uint64_t key = artist_keys[i];
                double repeats = 0.0;
                auto it = artist_repeat.find(key);
                if (it != artist_repeat.end()) repeats = (double)it->second;
                double penalty = 0.20 * repeats;
                if (has_previous_artist && key == previous_artist) penalty += 0.50;
                adjusted -= diversity_weight * penalty;
            }
            if (!found || adjusted > best_score + 1e-12 ||
                (std::fabs(adjusted - best_score) <= 1e-12 && i < best)) {
                best = i;
                best_score = adjusted;
                found = true;
            }
        }
        if (!found) break;
        used[best] = true;
        ranked_out[position] = (int32_t)best;
        previous_artist = artist_keys[best];
        has_previous_artist = true;
        artist_repeat[previous_artist] += 1;
    }
    return RK_RANK_OK;
}

double rk_train_step(
    double *weights,
    double *bias,
    const double *positive,
    const double *negative,
    double learning_rate,
    double l2)
{
    constexpr double invalid = std::numeric_limits<double>::quiet_NaN();
    if (weights == nullptr || positive == nullptr || negative == nullptr) return invalid;
    if (!std::isfinite(learning_rate) || learning_rate <= 0.0) return invalid;
    if (!std::isfinite(l2) || l2 < 0.0) return invalid;
    if (!all_finite(weights, FeatureCount)) return invalid;
    if (!all_finite(positive, FeatureCount) || !all_finite(negative, FeatureCount)) return invalid;

    double gradient[FeatureCount];
    double updated[FeatureCount];
    double margin = 0.0;
    for (size_t i = 0; i < FeatureCount; ++i) {
        gradient[i] = positive[i] - negative[i];
        margin += weights[i] * gradient[i];
    }
    double probability = 1.0 / (1.0 + std::exp(-margin));
    if (!std::isfinite(probability)) return invalid;
    double factor = 1.0 - probability;
    for (size_t i = 0; i < FeatureCount; ++i) {
        updated[i] = weights[i] + learning_rate * (factor * gradient[i] - l2 * weights[i]);
        if (!std::isfinite(updated[i])) return invalid;
    }

    // The bias is shared by both sides of the pair, so it cancels out of
    // the margin: pairwise training has no bias gradient. Only the L2
    // shrink applies, otherwise the bias ratchets against its clamp.
    double current_bias = bias != nullptr ? *bias : 0.0;
    double updated_bias = current_bias * (1.0 - learning_rate * l2);
    if (!std::isfinite(updated_bias)) updated_bias = current_bias;

    // Commit only after every value is known to be finite, so a failed
    // step leaves the caller's weights and bias untouched.
    std::memcpy(weights, updated, sizeof(updated));
    if (bias != nullptr) *bias = updated_bias;
    return -std::log(std::max(probability, 1e-12));
}

int32_t rk_topk_cosine(
    const double *query,
    const double *matrix,
    size_t count,
    size_t dims,
    size_t k,
    int32_t *indices_out,
    double *scores_out)
{
    if (query == nullptr || matrix == nullptr || indices_out == nullptr || scores_out == nullptr) {
        return RK_RANK_ERR_NULL;
    }
    if (count == 0 || dims == 0 || k == 0) return RK_RANK_ERR_EMPTY;
    if (count > RK_RANK_MAX_CANDIDATES || dims > RK_RANK_MAX_DIMS) {
        return RK_RANK_ERR_TOO_LARGE;
    }
    if (!all_finite(query, dims)) return RK_RANK_ERR_INVALID;

    double query_norm_squared = 0.0;
    for (size_t d = 0; d < dims; ++d) query_norm_squared += query[d] * query[d];
    if (!std::isfinite(query_norm_squared)) return RK_RANK_ERR_INVALID;
    double query_norm = std::sqrt(query_norm_squared);

    const size_t limit = std::min(k, count);
    std::vector<ScoredRow> best;
    best.reserve(limit);

    for (size_t row = 0; row < count; ++row) {
        const double *vector = matrix + row * dims;
        if (!all_finite(vector, dims)) return RK_RANK_ERR_INVALID;
        double dot = 0.0;
        double norm_squared = 0.0;
        for (size_t d = 0; d < dims; ++d) {
            dot += query[d] * vector[d];
            norm_squared += vector[d] * vector[d];
        }
        // A true cosine: a zero-norm vector (or query) has no defined
        // direction, so it scores 0 rather than its raw dot product.
        double similarity = 0.0;
        if (query_norm > 0.0 && norm_squared > 0.0) {
            double value = dot / (query_norm * std::sqrt(norm_squared));
            if (std::isfinite(value)) similarity = std::clamp(value, -1.0, 1.0);
        }
        const ScoredRow candidate{similarity, row};
        if (best.size() < limit) {
            // Linear insertion into the k-best list: k is a small limit,
            // so this is O(k) per row and never a re-sort of the whole
            // list.
            auto position = std::lower_bound(best.begin(), best.end(), candidate, ranks_before);
            best.insert(position, candidate);
        } else if (ranks_before(candidate, best.back())) {
            auto position = std::lower_bound(best.begin(), best.end(), candidate, ranks_before);
            best.insert(position, candidate);
            best.pop_back();
        }
    }

    for (size_t i = 0; i < best.size(); ++i) {
        indices_out[i] = (int32_t)best[i].row;
        scores_out[i] = best[i].score;
    }
    return (int32_t)best.size();
}

RKRankStatus rk_kmeans(
    const double *points,
    size_t count,
    size_t dims,
    size_t k,
    size_t iterations,
    uint64_t *assignments_out,
    double *centroids_out)
{
    if (points == nullptr || assignments_out == nullptr || centroids_out == nullptr) {
        return RK_RANK_ERR_NULL;
    }
    if (count == 0 || dims == 0 || k == 0) return RK_RANK_ERR_EMPTY;
    if (k > count) return RK_RANK_ERR_CAPACITY;
    if (count > RK_RANK_MAX_CANDIDATES || dims > RK_RANK_MAX_DIMS) {
        return RK_RANK_ERR_TOO_LARGE;
    }
    if (!all_finite(points, count * dims)) return RK_RANK_ERR_INVALID;
    // A caller-supplied iteration count is bounded here; an unbounded
    // `size_t` would otherwise mean an unbounded loop.
    if (iterations > RK_RANK_MAX_ITERATIONS) iterations = RK_RANK_MAX_ITERATIONS;

    auto distance = [&](size_t row, const double *centroid) {
        double sum = 0.0;
        for (size_t d = 0; d < dims; ++d) {
            double delta = points[row * dims + d] - centroid[d];
            sum += delta * delta;
        }
        return sum;
    };

    std::vector<double> centroids(k * dims, 0.0);
    std::copy_n(points, dims, centroids.begin());

    // Farthest-first seeding: deterministic, no randomness.
    std::vector<double> nearest(count, std::numeric_limits<double>::infinity());
    for (size_t seed = 1; seed < k; ++seed) {
        size_t farthest = 0;
        double farthest_distance = -1.0;
        for (size_t row = 0; row < count; ++row) {
            double d = distance(row, &centroids[(seed - 1) * dims]);
            if (d < nearest[row]) nearest[row] = d;
            if (nearest[row] > farthest_distance + 1e-12) {
                farthest_distance = nearest[row];
                farthest = row;
            }
        }
        std::copy_n(points + farthest * dims, dims, centroids.begin() + seed * dims);
    }

    std::vector<uint64_t> assignments(count, 0);
    for (size_t iteration = 0; iteration < iterations; ++iteration) {
        bool changed = false;
        for (size_t row = 0; row < count; ++row) {
            size_t best = 0;
            double best_distance = std::numeric_limits<double>::infinity();
            for (size_t cluster = 0; cluster < k; ++cluster) {
                double d = distance(row, &centroids[cluster * dims]);
                if (d < best_distance - 1e-12) {
                    best_distance = d;
                    best = cluster;
                }
            }
            if (assignments[row] != best) {
                assignments[row] = best;
                changed = true;
            }
        }

        std::vector<double> sums(k * dims, 0.0);
        std::vector<size_t> sizes(k, 0);
        for (size_t row = 0; row < count; ++row) {
            size_t cluster = (size_t)assignments[row];
            sizes[cluster] += 1;
            for (size_t d = 0; d < dims; ++d) sums[cluster * dims + d] += points[row * dims + d];
        }
        for (size_t cluster = 0; cluster < k; ++cluster) {
            if (sizes[cluster] == 0) continue;
            for (size_t d = 0; d < dims; ++d) {
                centroids[cluster * dims + d] = sums[cluster * dims + d] / (double)sizes[cluster];
            }
        }
        if (!changed) break;
    }

    for (size_t row = 0; row < count; ++row) assignments_out[row] = assignments[row];
    std::copy(centroids.begin(), centroids.end(), centroids_out);
    return RK_RANK_OK;
}
