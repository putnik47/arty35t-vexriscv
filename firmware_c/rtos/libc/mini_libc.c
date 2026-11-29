/* Минимальная libc для FreeRTOS без стандартной библиотеки. Собирается с
   -fno-builtin, чтобы компилятор не превратил эти циклы в вызов самих себя. */
#include <string.h>
#include <stdint.h>

void *memset(void *d, int c, size_t n) {
    uint8_t *p = d;
    while (n--) *p++ = (uint8_t)c;
    return d;
}
void *memcpy(void *d, const void *s, size_t n) {
    uint8_t *pd = d; const uint8_t *ps = s;
    if ((((uintptr_t)pd | (uintptr_t)ps) & 3) == 0) {
        for (; n >= 4; n -= 4, pd += 4, ps += 4) *(uint32_t *)pd = *(const uint32_t *)ps;
    }
    while (n--) *pd++ = *ps++;
    return d;
}
void *memmove(void *d, const void *s, size_t n) {
    uint8_t *pd = d; const uint8_t *ps = s;
    if (pd < ps) { while (n--) *pd++ = *ps++; }
    else         { pd += n; ps += n; while (n--) *--pd = *--ps; }
    return d;
}
int memcmp(const void *a, const void *b, size_t n) {
    const uint8_t *x = a, *y = b;
    for (; n; n--, x++, y++) if (*x != *y) return *x - *y;
    return 0;
}
size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}
