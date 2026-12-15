#ifndef MOON_TEMPERATURE_BRIDGE_H
#define MOON_TEMPERATURE_BRIDGE_H
#include <stdint.h>
// Read-only SMC transport. No write opcode is exposed.
uint32_t MoonSMCOpen(void);
void MoonSMCClose(uint32_t connection);
int MoonSMCRead(uint32_t connection, const char *key, uint32_t *type, uint8_t bytes[32], uint32_t *length);
// 64-bit kernel interface counters, without opening a socket or sending traffic.
int MoonNetworkRead(const char *name, uint32_t *index, uint64_t *received, uint64_t *sent);

#endif
