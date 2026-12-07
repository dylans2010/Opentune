#ifndef AE_RT_WATCHDOG_H
#define AE_RT_WATCHDOG_H

#include "ae_rt_types.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Debug/diagnostic tripwire for the real-time thread.
///
/// The audio callback brackets its work with `ae_rt_watchdog_enter_render` /
/// `ae_rt_watchdog_exit_render`. Any code path that knows it may allocate or lock calls the
/// corresponding `note_` function; inside a render bracket that is a violation. The SDK's own
/// allocator wrappers call `note_allocation`, and CAERuntimeTests uses the counters to prove the
/// offline render path never touches the heap after warm-up.
void ae_rt_watchdog_set_enabled(int enabled);
int ae_rt_watchdog_is_enabled(void);
void ae_rt_watchdog_enter_render(void);
void ae_rt_watchdog_exit_render(void);
int ae_rt_watchdog_is_in_render(void);
void ae_rt_watchdog_note_allocation(void);
void ae_rt_watchdog_note_lock(void);
void ae_rt_watchdog_note_underrun(void);
uint64_t ae_rt_watchdog_violations(void);
uint64_t ae_rt_watchdog_allocation_violations(void);
uint64_t ae_rt_watchdog_lock_violations(void);
uint64_t ae_rt_watchdog_underruns(void);
void ae_rt_watchdog_reset(void);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_RT_WATCHDOG_H
