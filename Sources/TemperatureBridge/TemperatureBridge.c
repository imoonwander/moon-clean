#include "TemperatureBridge.h"
#include <IOKit/IOKitLib.h>
#include <string.h>
#include <stddef.h>

typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t value;
    uint8_t bytes[32];
} SMCMessage;
_Static_assert(sizeof(SMCMessage) == 80, "SMC ABI size mismatch");
_Static_assert(offsetof(SMCMessage, command) == 42 && offsetof(SMCMessage, bytes) == 48, "SMC ABI offset mismatch");

uint32_t MoonSMCOpen(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return 0;
    io_connect_t connection = 0;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    return result == KERN_SUCCESS ? connection : 0;
}
void MoonSMCClose(uint32_t connection) { if (connection) IOServiceClose(connection); }
static int query(uint32_t connection, SMCMessage *input, SMCMessage *output) {
    size_t length = sizeof(*output);
    memset(output, 0, length);
    return IOConnectCallStructMethod(connection, 2, input, sizeof(*input), output, &length) == KERN_SUCCESS
        && length == sizeof(*output) && output->result == 0;
}
int MoonSMCRead(uint32_t connection, const char *key, uint32_t *type, uint8_t bytes[32], uint32_t *length) {
    if (!connection || !key || strlen(key) != 4) return 0;
    SMCMessage input = {0}, output = {0};
    for (int i = 0; i < 4; i++) input.key = (input.key << 8) | (uint8_t)key[i];
    input.command = 9; // key metadata only
    if (!query(connection, &input, &output) || !output.info.size || output.info.size > 32) return 0;
    *type = output.info.type;
    *length = output.info.size;
    input.info.size = *length;
    input.command = 5; // read bytes only
    if (!query(connection, &input, &output)) return 0;
    memcpy(bytes, output.bytes, *length);
    return 1;
}
