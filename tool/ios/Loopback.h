#include <Security/SecKey.h>
#ifdef __cplusplus
extern "C" {
#endif
void testWire(SecKeyRef key, const char *directory, int dual);
void testHandoff(SecKeyRef key, const char *primary, const char *alternate);
#ifdef __cplusplus
}
#endif
