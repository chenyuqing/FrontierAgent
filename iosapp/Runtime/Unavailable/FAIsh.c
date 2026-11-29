#include "FAIsh.h"
int fa_ish_available(void) { return 0; }
int fa_ish_boot(const char *root, const char *work) { return -1000; }
uint64_t fa_ish_ticket(void) { return 0; }
void fa_ish_cancel(uint64_t ticket) {}
int fa_ish_run(uint64_t ticket, int argc, const char *const *argv, int envc, const char *const *env,
               const char *input, const char *output, const char *errors, unsigned timeout_seconds) { return -1000; }
