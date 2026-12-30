#include "ReceiverUSB.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdlib.h>

// Only the receiver's vendor-specific interface. Leave Core Audio, HID
// and the accessory interface alone. Never seize it from another utility.
typedef IOUSBInterfaceInterface500 **Interface;
struct RelayUSB {
    Interface interface;
    UInt8 pipe;
};

static int property(io_service_t service, CFStringRef key) {
    CFTypeRef number = IORegistryEntryCreateCFProperty(service, key, NULL, 0);
    int value = -1;
    if (number) {
        if (CFGetTypeID(number) == CFNumberGetTypeID())
            CFNumberGetValue(number, kCFNumberIntType, &value);
        CFRelease(number);
    }
    return value;
}

static Interface find_receiver(void) {
    io_iterator_t iter;
    if (IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IOUSBHostInterface"), &iter)) return NULL;
    io_service_t match = 0, service;
    while ((service = IOIteratorNext(iter))) {
        if (property(service, CFSTR("idVendor")) == 0x2ca3 &&
            property(service, CFSTR("idProduct")) == 0x4015 &&
            property(service, CFSTR("bInterfaceNumber")) == 4 &&
            property(service, CFSTR("bInterfaceClass")) == 255) {
            if (match) {
                IOObjectRelease(match);
                IOObjectRelease(service);
                match = 0;
                break;
            }
            match = service;
        } else {
            IOObjectRelease(service);
        }
    }
    IOObjectRelease(iter);
    if (!match) return NULL;
    IOCFPlugInInterface **plugin = NULL;
    Interface iface = NULL;
    SInt32 score;
    if (!IOCreatePlugInInterfaceForService(match, kIOUSBInterfaceUserClientTypeID,
            kIOCFPlugInInterfaceID, &plugin, &score) && plugin) {
        (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID500),
                                 (void **)&iface);
        (*plugin)->Release(plugin);
    }
    IOObjectRelease(match);
    return iface;
}

void relay_close(RelayUSB *usb) {
    if (!usb) return;
    Interface i = usb->interface;
    (*i)->SetAlternateInterface(i, 0);
    (*i)->USBInterfaceClose(i);
    (*i)->Release(i);
    free(usb);
}

RelayUSB *relay_open(void) {
    Interface i = find_receiver();
    if (!i) return NULL;
    if ((*i)->USBInterfaceOpen(i)) {
        (*i)->Release(i);
        return NULL;
    }
    UInt8 alt, count;
    RelayUSB *usb = calloc(1, sizeof(*usb));
    if (!usb || (*i)->GetAlternateSetting(i, &alt) || alt != 0 ||
        (*i)->SetAlternateInterface(i, 1)) {
        free(usb);
        (*i)->USBInterfaceClose(i);
        (*i)->Release(i);
        return NULL;
    }
    usb->interface = i;
    if (!(*i)->GetNumEndpoints(i, &count)) {
        for (int p = 1; p <= count; ++p) {
            UInt8 direction, number, type, interval;
            UInt16 size;
            if (!(*i)->GetPipeProperties(i, p, &direction, &number, &type, &size, &interval) &&
                direction == kUSBIn && number == 1 && type == kUSBBulk) {
                usb->pipe = p;
                return usb;
            }
        }
    }
    relay_close(usb);
    return NULL;
}

int relay_read(RelayUSB *usb, uint8_t *buffer, uint32_t capacity) {
    Interface i = usb->interface;
    UInt32 size = capacity;
    IOReturn result = (*i)->ReadPipeTO(i, usb->pipe, buffer, &size, 650, 700);
    return result == kIOReturnSuccess ? (int)size : -1;
}
