#include "ae_rt_watchdog.h"

#include <atomic>

namespace {
std::atomic<int> g_enabled{0};
std::atomic<uint64_t> g_allocationViolations{0};
std::atomic<uint64_t> g_lockViolations{0};
std::atomic<uint64_t> g_underruns{0};
thread_local int t_inRender = 0;
}

extern "C" {

void ae_rt_watchdog_set_enabled(int enabled) { g_enabled.store(enabled, std::memory_order_release); }
int ae_rt_watchdog_is_enabled(void) { return g_enabled.load(std::memory_order_acquire); }

void ae_rt_watchdog_enter_render(void) { ++t_inRender; }
void ae_rt_watchdog_exit_render(void) { if (t_inRender > 0) { --t_inRender; } }
int ae_rt_watchdog_is_in_render(void) { return t_inRender > 0 ? 1 : 0; }

void ae_rt_watchdog_note_allocation(void) {
    if (t_inRender > 0 && g_enabled.load(std::memory_order_relaxed) != 0) {
        g_allocationViolations.fetch_add(1, std::memory_order_relaxed);
    }
}

void ae_rt_watchdog_note_lock(void) {
    if (t_inRender > 0 && g_enabled.load(std::memory_order_relaxed) != 0) {
        g_lockViolations.fetch_add(1, std::memory_order_relaxed);
    }
}

void ae_rt_watchdog_note_underrun(void) { g_underruns.fetch_add(1, std::memory_order_relaxed); }

uint64_t ae_rt_watchdog_violations(void) {
    return g_allocationViolations.load(std::memory_order_relaxed)
        + g_lockViolations.load(std::memory_order_relaxed);
}

uint64_t ae_rt_watchdog_allocation_violations(void) {
    return g_allocationViolations.load(std::memory_order_relaxed);
}

uint64_t ae_rt_watchdog_lock_violations(void) {
    return g_lockViolations.load(std::memory_order_relaxed);
}

uint64_t ae_rt_watchdog_underruns(void) { return g_underruns.load(std::memory_order_relaxed); }

void ae_rt_watchdog_reset(void) {
    g_allocationViolations.store(0, std::memory_order_relaxed);
    g_lockViolations.store(0, std::memory_order_relaxed);
    g_underruns.store(0, std::memory_order_relaxed);
}

} // extern "C"
