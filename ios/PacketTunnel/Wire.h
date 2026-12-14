#ifndef FORTIS_IOS_WIRE_H
#define FORTIS_IOS_WIRE_H
#include <Security/SecKey.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
// Synchronous. The caller retains the key and owns both descriptors.
void FWTransfer(int packets, int control, const char *directory, const char *gateway,
                int port, bool dual, SecKeyRef signer);
#ifdef __cplusplus
}
#endif
#endif
