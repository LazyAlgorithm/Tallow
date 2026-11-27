#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int32_t tn_atomic_file_write(const char*, const void*, int64_t);
static int phase, interrupt_process, calls;
int tn_atomic_file_test_phase(int current) {
    if (current != phase) return 1;
    // Fail/interrupt the second chunk, proving a partially written temporary is safe too.
    if (phase == 1 && ++calls == 1) return 1;
    if (interrupt_process) _exit(73);
    return 0;
}
int main(int argc, char** argv) {
    if (argc != 5) return 99;
    phase = atoi(argv[2]); interrupt_process = atoi(argv[3]);
    char* bytes = malloc(200000);
    if (!bytes) return 98;
    memset(bytes, 'N', 200000);
    int result = tn_atomic_file_write(argv[1], bytes, 200000);
    if (result != atoi(argv[4])) { fprintf(stderr, "unexpected result %d\n", result); free(bytes); return 1; }
    if (tn_atomic_file_write(NULL, bytes, 1) || tn_atomic_file_write("", bytes, 1) ||
        tn_atomic_file_write(argv[1], NULL, 1) || tn_atomic_file_write(argv[1], bytes, -1)) return 2;
    free(bytes);
    return 0;
}
