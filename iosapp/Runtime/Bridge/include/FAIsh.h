#ifndef FA_ISH_H
#define FA_ISH_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// All filesystem arguments are host paths except argv, whose paths are guest paths.
int fa_ish_available(void);
int fa_ish_boot(const char *root, const char *work);
uint64_t fa_ish_ticket(void);
void fa_ish_cancel(uint64_t ticket);
// Serial, blocking worker API. Never call from the UI thread.
// Negative statuses: -1000 unavailable, -1001 cancelled, -1002 timeout,
// -1003 output limit, -1004 setup failure, -1005 runtime requires restart.
// boot also returns -1006 if the process is already bound to another root/work.
int fa_ish_run(uint64_t ticket, int argc, const char *const *argv,
               int envc, const char *const *env,
               const char *input, const char *output, const char *errors,
               unsigned timeout_seconds);
#ifdef __cplusplus
}
#endif
#endif
