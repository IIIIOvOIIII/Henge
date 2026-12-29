#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum Fault { NONE, DATA_EIO, DATA_EINVAL, DATA_ENOTSUP, DATA_EINTR,
             HOLE_EIO, HOLE_EINVAL, HOLE_ENOTSUP, HOLE_EINTR, SECOND_DATA_EIO,
             SECOND_DATA_EINVAL, SECOND_DATA_ENOTSUP };
static enum Fault fault;
static unsigned data_calls, hole_calls;
static off_t injected_lseek(int fd, off_t offset, int whence);
#define lseek injected_lseek
#include "../host/hvsparse.c"
#undef lseek

static int failures;
#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAIL line %d, fault %d: %s\n", __LINE__, fault, #cond); failures++; } } while (0)

static off_t injected_lseek(int fd, off_t offset, int whence) {
    int error = 0;
    if (whence == SEEK_DATA) {
        data_calls++;
        if (fault == DATA_EIO) error = EIO;
        if (fault == DATA_EINVAL) error = EINVAL;
        if (fault == DATA_ENOTSUP) error = ENOTSUP;
        if (fault == DATA_EINTR && data_calls == 1) error = EINTR;
        if (fault == SECOND_DATA_EIO || fault == SECOND_DATA_EINVAL || fault == SECOND_DATA_ENOTSUP) {
            if (data_calls == 1) return 0;
            error = fault == SECOND_DATA_EIO ? EIO : fault == SECOND_DATA_EINVAL ? EINVAL : ENOTSUP;
        }
    }
    if (whence == SEEK_HOLE) {
        hole_calls++;
        if (fault == HOLE_EIO) error = EIO;
        if (fault == HOLE_EINVAL) error = EINVAL;
        if (fault == HOLE_ENOTSUP) error = ENOTSUP;
        if (fault == HOLE_EINTR && hole_calls == 1) error = EINTR;
        if (fault == SECOND_DATA_EIO || fault == SECOND_DATA_EINVAL || fault == SECOND_DATA_ENOTSUP) return 4096;
    }
    if (error) { errno = error; return -1; }
    return lseek(fd, offset, whence);
}

static void roundtrip(const char *input, const char *packed, const char *output,
                      enum Fault mode, int should_fail, int sparse) {
    const size_t size = sparse == 3 ? CHUNK + 512 : sparse ? 1024 * 1024 : 32768;
    uint8_t *expected = calloc(1, size), *actual = malloc(size);
    CHECK(expected && actual);
    if (!expected || !actual) exit(2);
    int fd = open(input, O_RDWR | O_CREAT | O_TRUNC, 0600);
    CHECK(fd >= 0);
    if (fd < 0) exit(2);
    CHECK(ftruncate(fd, (off_t)size) == 0);
    if (sparse == 3) {
        for (size_t i = 0; i < size; i++) expected[i] = (uint8_t)(i % 251 + 1);
        CHECK(write_all(fd, expected, size) == 0);
    } else if (sparse != 2) {
        for (size_t i = 0; i < 512; i++) {
            expected[i] = (uint8_t)(i % 251 + 1);
            expected[size - 8192 + i] = (uint8_t)(255 - i % 251);
        }
        CHECK(pwrite(fd, expected, 512, 0) == 512);
        CHECK(pwrite(fd, expected + size - 8192, 512, (off_t)size - 8192) == 512);
    }
    CHECK(close(fd) == 0);
    fault = mode; data_calls = hole_calls = 0;
    int rc = hv_sparse_pack(input, packed);
    CHECK(rc == (should_fail ? -1 : 0));
    if (mode == DATA_EINTR) CHECK(data_calls >= 2);
    if (mode == HOLE_EINTR) CHECK(hole_calls >= 2);
    if (should_fail) {
        CHECK(hv_sparse_unpack(packed, output, NULL, NULL) == -1);
    } else {
        CHECK(hv_sparse_unpack(packed, output, NULL, NULL) == 0);
        fd = open(output, O_RDONLY);
        CHECK(fd >= 0);
        struct stat st;
        CHECK(fstat(fd, &st) == 0 && st.st_size == (off_t)size);
        CHECK(read_all(fd, actual, size) == 0);
        CHECK(memcmp(actual, expected, size) == 0);
        CHECK(close(fd) == 0);
    }
    free(expected); free(actual);
}

int main(void) {
    char directory[] = "/tmp/henge-sparse-XXXXXX";
    if (!mkdtemp(directory)) return 2;
    char input[256], packed[256], output[256];
    snprintf(input, sizeof input, "%s/input.raw", directory);
    snprintf(packed, sizeof packed, "%s/packed.hvsparse", directory);
    snprintf(output, sizeof output, "%s/output.raw", directory);
    const enum Fault modes[] = {NONE, DATA_EIO, DATA_EINVAL, DATA_ENOTSUP, DATA_EINTR,
                               HOLE_EIO, HOLE_EINVAL, HOLE_ENOTSUP, HOLE_EINTR, SECOND_DATA_EIO,
                               SECOND_DATA_EINVAL, SECOND_DATA_ENOTSUP};
    for (size_t i = 0; i < sizeof modes / sizeof modes[0]; i++) {
        enum Fault mode = modes[i];
        roundtrip(input, packed, output, mode,
                  mode == DATA_EIO || mode == HOLE_EIO || mode == SECOND_DATA_EIO, 0);
    }
    roundtrip(input, packed, output, NONE, 0, 1);
    roundtrip(input, packed, output, NONE, 0, 2);
    roundtrip(input, packed, output, NONE, 0, 3);
    roundtrip(input, packed, output, DATA_EINVAL, 0, 3);
    CHECK(unlink(input) == 0);
    CHECK(unlink(packed) == 0);
    CHECK(unlink(output) == 0);
    CHECK(rmdir(directory) == 0);
    if (!failures) puts("Sparse file roundtrips and seek failure handling passed");
    return failures ? 1 : 0;
}
