#ifndef SMC_BRIDGE_H
#define SMC_BRIDGE_H

#include <stdint.h>

/// Opens the connection to AppleSMC. Returns 0 on success or a kern_return_t.
int smc_open(void);

void smc_close(void);

/// Reads a key. On success fills up to 32 bytes, the data size and the four
/// character type code, and returns 0; otherwise the SMC result code or -1.
int smc_read(const char *key, uint8_t *bytes, uint32_t *size, char type[5]);

/// Writes a key whose size must match the size the SMC reports for it.
/// Returns 0 on success, otherwise the SMC result code or -1.
int smc_write(const char *key, const uint8_t *bytes, uint32_t size);

#endif
