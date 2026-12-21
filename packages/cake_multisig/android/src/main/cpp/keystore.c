#include <jni.h>
#include <stdint.h>
#include <stddef.h>

extern int64_t cake_multisig_deposit_wrapping_key(uint8_t *, size_t);
extern void cake_multisig_purge_wrapping_key(void);

JNIEXPORT jlong JNICALL
Java_com_cakewallet_cake_1multisig_KeyStoreBridge_deposit(JNIEnv *env, jclass type, jbyteArray key) {
    if (!key || (*env)->GetArrayLength(env, key) != 32) return 0;
    jbyte *data = (*env)->GetByteArrayElements(env, key, NULL);
    if (!data) return 0;
    // The Rust deposit clears the supplied buffer before returning the token.
    int64_t token = cake_multisig_deposit_wrapping_key((uint8_t *)data, 32);
    (*env)->ReleaseByteArrayElements(env, key, data, 0);
    return token;
}

JNIEXPORT void JNICALL
Java_com_cakewallet_cake_1multisig_KeyStoreBridge_purge(JNIEnv *env, jclass type) {
    cake_multisig_purge_wrapping_key();
}
