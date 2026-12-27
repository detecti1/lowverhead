// security import expects a seekable file. Read the private key from a pipe instead.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static void check(OSStatus status) {
    if (status == errSecSuccess) return;
    CFShow(SecCopyErrorMessageString(status, NULL));
    exit(1);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2 || isatty(STDIN_FILENO)) return 2;
        NSData *key = [[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
        if (!key.length) return 1;
        SecKeychainRef login = NULL;
        SecTrustedApplicationRef codesign = NULL;
        SecAccessRef access = NULL;
        check(SecKeychainOpen(argv[1], &login));
        check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign", &codesign));
        check(SecAccessCreate(CFSTR("Lowverhead Local Signing"), (CFArrayRef)@[(id)codesign], &access));
        SecItemImportExportKeyParameters options = {
            .version = SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION,
            .flags = kSecKeyImportOnlyOne,
            .accessRef = access,
            .keyUsage = (CFArrayRef)@[(id)kSecAttrCanSign],
            .keyAttributes = (CFArrayRef)@[(id)kSecAttrIsPermanent, (id)kSecAttrIsSensitive]
        };
        SecExternalFormat format = kSecFormatOpenSSL;
        SecExternalItemType type = kSecItemTypePrivateKey;
        check(SecItemImport((CFDataRef)key, NULL, &format, &type, 0, &options, login, NULL));
    }
    return 0;
}
