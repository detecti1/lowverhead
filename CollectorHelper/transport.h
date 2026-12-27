#include <stddef.h>
#include <stdint.h>

typedef size_t (*collect_fn)(uint8_t *buffer, size_t capacity);
void serve_ram(const char *name, const char *hash, unsigned int uid, collect_fn collect);
int get_ram(const char *name, const char *hash, int system_domain, uint8_t *buffer, size_t capacity);
