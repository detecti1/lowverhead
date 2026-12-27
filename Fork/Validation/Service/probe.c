#include <Security/Security.h>
#include <err.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <xpc/xpc.h>

static int cpu_count(void) {
    int count;
    size_t size = sizeof(count);
    if (sysctlbyname("hw.logicalcpu", &count, &size, NULL, 0) || size != sizeof(count) || count <= 0)
        errx(1, "cannot read logical CPU count");
    return count;
}

#ifdef TRUSTED_CLIENT
static OSStatus check_sender(xpc_object_t message, SecRequirementRef requirement) {
    SecCodeRef sender;
    OSStatus status = SecCodeCreateWithXPCMessage(message, kSecCSDefaultFlags, &sender);
    if (status != errSecSuccess)
        return errSecNotAvailable;
    status = SecCodeCheckValidity(sender, kSecCSDefaultFlags, requirement);
    CFRelease(sender);
    return status;
}

int main(int argc, char **argv) {
    if (geteuid() == 0 || argc != 2)
        errx(1, "expected a user-domain Mach service name");
    SecRequirementRef requirement;
    CFStringRef rule = CFSTR("cdhash H\"" TRUSTED_CLIENT "\"");
    OSStatus status = SecRequirementCreateWithString(rule, kSecCSDefaultFlags, &requirement);
    if (status != errSecSuccess)
        errx(1, "invalid client requirement (%d)", status);

    xpc_connection_t listener = xpc_connection_create_mach_service(argv[1], NULL, XPC_CONNECTION_MACH_SERVICE_LISTENER);
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION)
            return;
        xpc_connection_set_event_handler(peer, ^(xpc_object_t request) {
            if (xpc_get_type(request) != XPC_TYPE_DICTIONARY)
                return;
            OSStatus decision = check_sender(request, requirement);
            if ((decision != errSecSuccess && decision != errSecCSReqFailed) || xpc_dictionary_get_count(request) != 0) {
                xpc_connection_cancel(peer);
                return;
            }
            xpc_object_t reply = xpc_dictionary_create_reply(request);
            if (!reply)
                return;
            // An empty reply exclusively signals an explicit signature mismatch.
            if (decision == errSecSuccess)
                xpc_dictionary_set_int64(reply, "count", cpu_count());
            xpc_connection_send_message(peer, reply);
            xpc_release(reply);
        });
        xpc_connection_activate(peer);
    });
    xpc_connection_activate(listener);
    dispatch_main();
}
#else
int main(int argc, char **argv) {
    if (geteuid() == 0 || argc != 3 || strlen(argv[2]) != 40 || strspn(argv[2], "0123456789abcdef") != 40)
        errx(1, "expected a user-domain Mach service name and server CDHash");
    alarm(10);
    dispatch_queue_t queue = dispatch_queue_create("lowverhead.validation." BUILD_NAME, DISPATCH_QUEUE_SERIAL);
    xpc_connection_t client = xpc_connection_create_mach_service(argv[1], queue, 0);
    char rule[64];
    snprintf(rule, sizeof(rule), "cdhash H\"%s\"", argv[2]);
    if (xpc_connection_set_peer_code_signing_requirement(client, rule) != 0)
        errx(1, "cannot require server signature");
    xpc_connection_set_event_handler(client, ^(xpc_object_t event) { (void)event; });
    xpc_connection_activate(client);
    xpc_object_t query = xpc_dictionary_create_empty();
    xpc_object_t reply = xpc_connection_send_message_with_reply_sync(client, query);
    if (reply == XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT) {
        puts("rejected: server signature mismatch");
        return 0;
    }
    if (xpc_get_type(reply) != XPC_TYPE_DICTIONARY)
        errx(1, "transport failed");
    if (xpc_dictionary_get_count(reply) == 0)
        puts("rejected: code requirement mismatch, no data");
    else if (xpc_dictionary_get_count(reply) == 1 && xpc_dictionary_get_int64(reply, "count") == cpu_count())
        puts("accepted: logical CPU count matches");
    else
        errx(1, "unexpected reply");
    return 0;
}
#endif
