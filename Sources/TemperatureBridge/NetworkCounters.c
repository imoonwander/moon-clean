#include "TemperatureBridge.h"
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <net/route.h>
#include <stdlib.h>
#include <string.h>

int MoonNetworkRead(const char *name, uint32_t *index, uint64_t *received, uint64_t *sent) {
    unsigned int wanted = if_nametoindex(name);
    if (!wanted) return 0;
    int mib[] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    size_t size = 0;
    if (sysctl(mib, 6, NULL, &size, NULL, 0) != 0 || !size) return 0;
    char *data = malloc(size);
    if (!data) return 0;
    if (sysctl(mib, 6, data, &size, NULL, 0) != 0) { free(data); return 0; }
    int found = 0;
    for (size_t offset = 0; offset + 4 <= size;) {
        // Route messages share only this four-byte prefix. Address messages are
        // shorter than if_msghdr and must not terminate interface enumeration.
        struct { uint16_t length; uint8_t version, type; } header;
        memcpy(&header, data + offset, sizeof(header));
        size_t length = header.length;
        if (length < sizeof(header) || length > size - offset) break;
        if (header.type == RTM_IFINFO2 && length >= sizeof(struct if_msghdr2)) {
            struct if_msghdr2 message;
            memcpy(&message, data + offset, sizeof(message));
            if (message.ifm_index == wanted) {
                *index = wanted;
                *received = message.ifm_data.ifi_ibytes;
                *sent = message.ifm_data.ifi_obytes;
                found = 1; break;
            }
        }
        offset += length;
    }
    free(data);
    return found;
}
