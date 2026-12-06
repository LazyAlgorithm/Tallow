/* glibc heap-call counter for the Linux physics release benchmark. */
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <errno.h>

extern void *__libc_malloc(size_t);
extern void *__libc_calloc(size_t, size_t);
extern void *__libc_realloc(void *, size_t);
extern void *__libc_memalign(size_t, size_t);

static _Atomic int counting;
static _Atomic uint64_t calls;

void tallow_release_alloc_start(void)
{
    atomic_store(&calls, 0);
    atomic_store(&counting, 1);
}

uint64_t tallow_release_alloc_stop(void)
{
    atomic_store(&counting, 0);
    return atomic_load(&calls);
}

static void count(void)
{
    if (atomic_load_explicit(&counting, memory_order_relaxed))
        atomic_fetch_add_explicit(&calls, 1, memory_order_relaxed);
}

void *malloc(size_t size)
{
    count();
    return __libc_malloc(size);
}

void *calloc(size_t count_, size_t size)
{
    count();
    return __libc_calloc(count_, size);
}

void *realloc(void *pointer, size_t size)
{
    count();
    return __libc_realloc(pointer, size);
}

void *aligned_alloc(size_t alignment, size_t size)
{
    count();
    return __libc_memalign(alignment, size);
}

int posix_memalign(void **pointer, size_t alignment, size_t size)
{
    if (alignment < sizeof(void *) || (alignment & (alignment - 1)) != 0)
        return EINVAL;
    count();
    void *allocated = __libc_memalign(alignment, size);
    if (!allocated)
        return ENOMEM;
    *pointer = allocated;
    return 0;
}
