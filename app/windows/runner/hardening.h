#ifndef RUNNER_HARDENING_H_
#define RUNNER_HARDENING_H_

// Narrows down which code can get into this process. Call before anything else.
void HardenProcess();

// Two copies would overwrite each other's library. False when another one runs;
// that one is brought to the front then.
bool IsOnlyCopy();

#endif  // RUNNER_HARDENING_H_
