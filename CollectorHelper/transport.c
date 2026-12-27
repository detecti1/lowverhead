#include "transport.h"
#include <Security/Security.h>
#include <err.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <xpc/xpc.h>

static void rule(char out[64], const char *hash) {
    if (strlen(hash) != 40 || strspn(hash, "0123456789abcdef") != 40)
        errx(1, "invalid cdhash");
    snprintf(out, 64, "cdhash H\"%s\"", hash);
}

#ifdef SERVICE
static OSStatus authenticate(xpc_object_t request, SecRequirementRef expected) {
    SecCodeRef sender;
    if (SecCodeCreateWithXPCMessage(request, kSecCSDefaultFlags, &sender) != errSecSuccess)
        return errSecNotAvailable;
    OSStatus status = SecCodeCheckValidity(sender, kSecCSDefaultFlags, expected);
    CFRelease(sender);
    return status;
}

void serve_ram(const char *name, const char *hash, unsigned int uid, collect_fn collect) {
    char text[64];
    rule(text, hash);
    CFStringRef expression = CFStringCreateWithCString(NULL, text, kCFStringEncodingASCII);
    SecRequirementRef expected;
    if (SecRequirementCreateWithString(expression, kSecCSDefaultFlags, &expected) != errSecSuccess)
        errx(1, "invalid requirement");
    CFRelease(expression);

    xpc_connection_t listener = xpc_connection_create_mach_service(name, NULL, XPC_CONNECTION_MACH_SERVICE_LISTENER);
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
        xpc_connection_set_event_handler(peer, ^(xpc_object_t request) {
            if (xpc_get_type(request) != XPC_TYPE_DICTIONARY) return;
            if (xpc_connection_get_euid(peer) != uid || xpc_dictionary_get_count(request) != 0) {
                xpc_connection_cancel(peer);
                return;
            }
            OSStatus status = authenticate(request, expected);
            if (status != errSecSuccess && status != errSecCSReqFailed) {
                xpc_connection_cancel(peer);
                return;
            }
            xpc_object_t reply = xpc_dictionary_create_reply(request);
            if (!reply) return;
            if (status == errSecSuccess) {
                uint8_t bytes[8192];
                size_t size = collect(bytes, sizeof(bytes));
                if (size > 0 && size <= sizeof(bytes))
                    xpc_dictionary_set_data(reply, "ram", bytes, size);
                else
                    xpc_dictionary_set_bool(reply, "failed", true);
            }
            // Only an explicit signature mismatch gets an empty response.
            xpc_connection_send_message(peer, reply);
            xpc_release(reply);
        });
        xpc_connection_activate(peer);
    });
    xpc_connection_activate(listener);
    dispatch_main();
}
#else
int get_ram(const char *name, const char *hash, int system_domain, uint8_t *buffer, size_t capacity) {
    char text[64];
    rule(text, hash);
    dispatch_queue_t queue = dispatch_queue_create("local.lowverhead.client", DISPATCH_QUEUE_SERIAL);
    uint64_t flags = system_domain ? XPC_CONNECTION_MACH_SERVICE_PRIVILEGED : 0;
    xpc_connection_t client = xpc_connection_create_mach_service(name, queue, flags);
    dispatch_release(queue);
    if (xpc_connection_set_peer_code_signing_requirement(client, text) != 0)
        errx(1, "cannot set requirement");
    xpc_connection_set_event_handler(client, ^(xpc_object_t event) { (void)event; });
    xpc_connection_activate(client);
    xpc_object_t query = xpc_dictionary_create_empty();
    xpc_object_t reply = xpc_connection_send_message_with_reply_sync(client, query);
    int result = -1;
    if (reply == XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT) {
        result = -2;
    } else if (xpc_get_type(reply) == XPC_TYPE_DICTIONARY) {
        size_t size = 0;
        const void *data = xpc_dictionary_get_data(reply, "ram", &size);
        if (xpc_dictionary_get_count(reply) == 0) result = -3;
        if (data && size && size <= capacity && xpc_dictionary_get_count(reply) == 1) {
            memcpy(buffer, data, size);
            result = (int)size;
        }
    }
    xpc_release(reply);
    xpc_release(query);
    xpc_connection_cancel(client);
    xpc_release(client);
    return result;
}
#endif
