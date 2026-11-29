#ifndef POWERUI_BRIDGE_H
#define POWERUI_BRIDGE_H

#include <stdbool.h>

typedef struct {
    /// False when PowerUI could not be loaded or did not answer.
    bool available;
    bool enabled;
    int limit;
} PowerUIStatus;

/// Asks PowerUIAgent, over the private PowerUI client, which charge limit it
/// is enforcing. Used to confirm that a preferences change was picked up.
PowerUIStatus powerui_status(void);

#endif
