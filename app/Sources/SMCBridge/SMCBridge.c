#include "SMCBridge.h"

#include <IOKit/IOKitLib.h>
#include <string.h>

// Layout expected by the AppleSMC user client; it has to stay byte-for-byte
// identical to the kernel's structure, 80 bytes on arm64.
typedef struct {
    uint8_t major, minor, build, reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version, length;
    uint32_t cpuPLimit, gpuPLimit, memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result, status, data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCParam;

enum {
    kSMCUserClientMethod = 2,
    kSMCReadBytes = 5,
    kSMCWriteBytes = 6,
    kSMCReadKeyInfo = 9,
};

static io_connect_t connection = IO_OBJECT_NULL;

static uint32_t key_code(const char *key) {
    return ((uint32_t)key[0] << 24) | ((uint32_t)key[1] << 16) | ((uint32_t)key[2] << 8) | (uint32_t)key[3];
}

static void type_name(uint32_t code, char type[5]) {
    type[0] = (char)(code >> 24);
    type[1] = (char)(code >> 16);
    type[2] = (char)(code >> 8);
    type[3] = (char)code;
    type[4] = 0;
}

static int call(SMCParam *input, SMCParam *output) {
    size_t size = sizeof(SMCParam);
    kern_return_t status = IOConnectCallStructMethod(connection, kSMCUserClientMethod, input, sizeof(SMCParam), output, &size);
    if (status != KERN_SUCCESS) {
        return -1;
    }
    return output->result;
}

static int key_info(uint32_t key, SMCKeyInfoData *info) {
    SMCParam input = {0}, output = {0};
    input.key = key;
    input.data8 = kSMCReadKeyInfo;
    int result = call(&input, &output);
    if (result == 0) {
        *info = output.keyInfo;
    }
    return result;
}

int smc_open(void) {
    if (connection != IO_OBJECT_NULL) {
        return 0;
    }
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == IO_OBJECT_NULL) {
        return -1;
    }
    kern_return_t status = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    return status;
}

void smc_close(void) {
    if (connection != IO_OBJECT_NULL) {
        IOServiceClose(connection);
        connection = IO_OBJECT_NULL;
    }
}

int smc_read(const char *key, uint8_t *bytes, uint32_t *size, char type[5]) {
    if (strlen(key) != 4) {
        return -1;
    }
    SMCKeyInfoData info;
    int result = key_info(key_code(key), &info);
    if (result != 0) {
        return result;
    }
    SMCParam input = {0}, output = {0};
    input.key = key_code(key);
    input.keyInfo.dataSize = info.dataSize;
    input.data8 = kSMCReadBytes;
    result = call(&input, &output);
    if (result != 0) {
        return result;
    }
    *size = info.dataSize > 32 ? 32 : info.dataSize;
    memcpy(bytes, output.bytes, *size);
    type_name(info.dataType, type);
    return 0;
}

int smc_write(const char *key, const uint8_t *bytes, uint32_t size) {
    if (strlen(key) != 4 || size > 32) {
        return -1;
    }
    SMCKeyInfoData info;
    int result = key_info(key_code(key), &info);
    if (result != 0) {
        return result;
    }
    if (info.dataSize != size) {
        return -1;
    }
    SMCParam input = {0}, output = {0};
    input.key = key_code(key);
    input.keyInfo.dataSize = size;
    input.data8 = kSMCWriteBytes;
    memcpy(input.bytes, bytes, size);
    return call(&input, &output);
}
