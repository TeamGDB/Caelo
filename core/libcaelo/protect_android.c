//go:build android && cgo

#include <jni.h>
#include <pthread.h>

// JNI references, unlike JNIEnv, can survive a call from another thread.
// Take a local reference before unlocking so stop/restart cannot free the
// service during protect(). Do not hold the lock over a call into Android.
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static JavaVM *vm;
static jobject service;
static jmethodID protect_socket;

JNIEXPORT jboolean JNICALL
Java_team_gdb_caelo_CaeloVpnService_registerProtector(JNIEnv *env, jobject owner, jboolean active) {
    pthread_mutex_lock(&lock);
    if (!active) {
        if (service && (*env)->IsSameObject(env, owner, service)) {
            (*env)->DeleteGlobalRef(env, service);
            service = NULL;
        }
        pthread_mutex_unlock(&lock);
        return JNI_TRUE;
    }
    jclass cls = (*env)->GetObjectClass(env, owner);
    jmethodID method = cls ? (*env)->GetMethodID(env, cls, "protect", "(I)Z") : NULL;
    if (!method || (*env)->GetJavaVM(env, &vm) != JNI_OK) {
        pthread_mutex_unlock(&lock);
        return JNI_FALSE;
    }
    jobject next = (*env)->NewGlobalRef(env, owner);
    if (!next) {
        pthread_mutex_unlock(&lock);
        return JNI_FALSE;
    }
    if (service) (*env)->DeleteGlobalRef(env, service);
    protect_socket = method;
    service = next;
    pthread_mutex_unlock(&lock);
    return JNI_TRUE;
}

int caelo_protect_transport(int fd) {
    pthread_mutex_lock(&lock);
    if (!service) {
        // A preflight before there is a VPN has no route to exclude.
        pthread_mutex_unlock(&lock);
        return 1;
    }
    JavaVM *runtime = vm;
    JNIEnv *env = NULL;
    jint state = (*runtime)->GetEnv(runtime, (void **)&env, JNI_VERSION_1_6);
    if (state == JNI_EDETACHED) {
        if ((*runtime)->AttachCurrentThread(runtime, &env, NULL) != JNI_OK) {
            pthread_mutex_unlock(&lock);
            return 0;
        }
    } else if (state != JNI_OK) {
        pthread_mutex_unlock(&lock);
        return 0;
    }
    jobject owner = (*env)->NewLocalRef(env, service);
    jmethodID method = protect_socket;
    pthread_mutex_unlock(&lock);
    jboolean ok = owner ? (*env)->CallBooleanMethod(env, owner, method, (jint)fd) : JNI_FALSE;
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        ok = JNI_FALSE;
    }
    if (owner) (*env)->DeleteLocalRef(env, owner);
    if (state == JNI_EDETACHED) (*runtime)->DetachCurrentThread(runtime);
    return ok == JNI_TRUE;
}
