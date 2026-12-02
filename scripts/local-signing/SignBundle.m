#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <dlfcn.h>
#include <stdio.h>

// The macOS signer accepts an in-memory identity, unlike the codesign CLI,
// which looks up signing identities through a keychain.
typedef OSStatus (*CreateSigner)(CFDictionaryRef, SecCSFlags, CFTypeRef *);
typedef OSStatus (*SignCode)(CFTypeRef, SecStaticCodeRef, SecCSFlags, CFErrorRef *);

static void checkStatus(OSStatus status, NSString *operation, NSError *detail) {
    if (status == errSecSuccess) return;
    NSString *message = detail.localizedDescription ?: CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
    fprintf(stderr, "%s failed (%d): %s\n", operation.UTF8String, (int)status,
            (message ?: @"Unknown error").UTF8String);
    exit(EXIT_FAILURE);
}

static NSString *leafFingerprint(id identity) {
    SecCertificateRef certificate = NULL;
    checkStatus(SecIdentityCopyCertificate((__bridge SecIdentityRef)identity, &certificate),
                @"Read signing certificate", nil);
    NSData *der = CFBridgingRelease(SecCertificateCopyData(certificate));
    CFRelease(certificate);

    // The code-requirement grammar uses a SHA-1 certificate fingerprint.
    // This fingerprint identifies the certificate. The signature uses SHA-256.
    unsigned char hash[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(der.bytes, (CC_LONG)der.length, hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:sizeof(hash) * 2];
    for (size_t index = 0; index < sizeof(hash); index++) [hex appendFormat:@"%02x", hash[index]];
    return hex;
}

static void signBundle(NSString *path, id identity, NSString *leaf, CreateSigner create, SignCode sign) {
    NSBundle *bundle = [NSBundle bundleWithPath:path.stringByStandardizingPath];
    NSString *identifier = bundle.bundleIdentifier;
    NSCharacterSet *characters = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_"];
    if (!identifier.length || [identifier rangeOfCharacterFromSet:characters.invertedSet].location != NSNotFound) {
        fprintf(stderr, "No valid bundle identifier at %s\n", path.UTF8String);
        exit(EXIT_FAILURE);
    }
    NSString *requirement = [NSString stringWithFormat:
        @"designated => identifier \"%@\" and certificate leaf = H\"%@\"", identifier, leaf];
    NSDictionary *parameters = @{@"signer": identity, @"requirements": requirement};

    SecStaticCodeRef code = NULL;
    checkStatus(SecStaticCodeCreateWithPath((__bridge CFURLRef)bundle.bundleURL, kSecCSDefaultFlags, &code),
                @"Open bundle for signing", nil);
    CFTypeRef signer = NULL;
    checkStatus(create((__bridge CFDictionaryRef)parameters, kSecCSDefaultFlags, &signer), @"Create signer", nil);
    CFErrorRef error = NULL;
    OSStatus result = sign(signer, code, kSecCSDefaultFlags, &error);
    CFRelease(signer);
    CFRelease(code);
    checkStatus(result, [@"Sign " stringByAppendingString:identifier], CFBridgingRelease(error));
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc < 4) return EXIT_FAILURE;
        CreateSigner create = dlsym(RTLD_DEFAULT, "SecCodeSignerCreate");
        SignCode sign = dlsym(RTLD_DEFAULT, "SecCodeSignerAddSignatureWithErrors");
        if (!create || !sign) {
            fputs("The macOS in-memory code signer is unavailable.\n", stderr);
            return EXIT_FAILURE;
        }

        NSString *archivePath = @(argv[1]);
        NSString *passwordPath = @(argv[2]);
        NSData *archive = [NSData dataWithContentsOfFile:archivePath];
        NSString *password = [[NSString stringWithContentsOfFile:passwordPath
                                                        encoding:NSUTF8StringEncoding error:NULL]
            stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
        if (!archive.length || !password.length) {
            fputs("The local signing identity or its passphrase is unreadable.\n", stderr);
            return EXIT_FAILURE;
        }

        NSDictionary *options = @{
            (__bridge NSString *)kSecImportExportPassphrase: password,
            (__bridge NSString *)kSecImportToMemoryOnly: @YES,
        };
        CFArrayRef imported = NULL;
        checkStatus(SecPKCS12Import((__bridge CFDataRef)archive, (__bridge CFDictionaryRef)options, &imported),
                    @"Import local signing identity into memory", nil);
        NSArray<NSDictionary *> *items = CFBridgingRelease(imported);
        id identity = items.firstObject[(__bridge NSString *)kSecImportItemIdentity];
        if (!identity) {
            fputs("The local signing archive does not contain a private key and certificate.\n", stderr);
            return EXIT_FAILURE;
        }
        NSString *leaf = leafFingerprint(identity);
        for (int index = 3; index < argc; index++) signBundle(@(argv[index]), identity, leaf, create, sign);
        return EXIT_SUCCESS;
    }
}
