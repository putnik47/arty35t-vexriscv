#ifndef MINI_STRING_H
#define MINI_STRING_H
/* Минимальный string.h для сборки без libc (-ffreestanding -nostdlib):
   ровно то, что нужно FreeRTOS и компилятору. Реализация — mini_libc.c. */
#include <stddef.h>
void  *memset(void *d, int c, size_t n);
void  *memcpy(void *d, const void *s, size_t n);
void  *memmove(void *d, const void *s, size_t n);
int    memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);
#endif
