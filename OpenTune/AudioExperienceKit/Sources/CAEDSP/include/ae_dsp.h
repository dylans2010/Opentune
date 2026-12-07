#ifndef AE_DSP_H
#define AE_DSP_H

/// Umbrella header for the Audio Experience real-time DSP kernel.
/// Every declaration here is plain C so Swift can import the module directly.

#include "ae_biquad_zdf.h"
#include "ae_dynamics.h"
#include "ae_resampler.h"
#include "ae_convolver.h"
#include "ae_hoa_spatial.h"
#include "ae_acoustics_fdn.h"
#include "ae_loudness_bs1770.h"
#include "ae_psychoacoustic.h"
#include "ae_time_pitch.h"
#include "ae_dsp_graph.h"

#endif // AE_DSP_H
