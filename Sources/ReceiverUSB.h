#include <stdint.h>

typedef struct RelayUSB RelayUSB;
RelayUSB *relay_open(void);
int relay_read(RelayUSB *usb, uint8_t *buffer, uint32_t capacity);
void relay_close(RelayUSB *usb);
