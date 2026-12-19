#ifndef FORTIS_IOS_WIRE_H
#define FORTIS_IOS_WIRE_H
#include <Security/SecKey.h>
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct FWHealth FWHealth;
FWHealth *FWHealthCreate(void);
void FWHealthDestroy(FWHealth *state);
void FWHealthArm(FWHealth *state, bool armed);
int FWLossPermille(FWHealth *state);
int FWJitterMs(FWHealth *state);
bool FWHealthSteady(FWHealth *state);
bool FWHealthFast(FWHealth *state);
uint64_t FWHealthReceived(FWHealth *state);
int64_t FWHealthControl(FWHealth *state);
int64_t FWHealthAge(FWHealth *state);
// Synchronous. The caller retains the key and owns both descriptors.
void FWTransferAuthorized(int packets, int control, const char *directory, const char *gateway,
                int port, bool dual, SecKeyRef signer, FWHealth *health, const char *ticket);
void FWTransfer(int packets, int control, const char *directory, const char *gateway,
                int port, bool dual, SecKeyRef signer, FWHealth *health);
#ifdef __cplusplus
}
#endif
#endif
