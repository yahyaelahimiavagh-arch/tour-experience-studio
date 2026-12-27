#include <jni.h>
#include <array>
#include <cstdint>
#include <cmath>
#include <new>
#include "tour_program_session.h"

namespace {
using Session = tes::TourProgramSession;
Session* session(jlong handle) noexcept {
  return reinterpret_cast<Session*>(static_cast<std::uintptr_t>(handle));
}
bool readBlock(JNIEnv* env, jshortArray data, std::array<jshort, Session::kFrames>& block) {
  if (!data || env->GetArrayLength(data) != static_cast<jsize>(block.size())) return false;
  env->GetShortArrayRegion(data, 0, static_cast<jsize>(block.size()), block.data());
  return !env->ExceptionCheck();
}
}
#define TES_JNI(name) Java_org_tourexperience_studio_program_NativeProgram_ ## name
extern "C" JNIEXPORT jlong JNICALL TES_JNI(create)(JNIEnv*, jclass) {
  auto* p = new (std::nothrow) Session;
  if (!p || !p->valid()) { delete p; return 0; }
  return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(p));
}
extern "C" JNIEXPORT void JNICALL TES_JNI(destroy)(JNIEnv*, jclass, jlong handle) { delete session(handle); }
extern "C" JNIEXPORT jboolean JNICALL TES_JNI(prepare)(JNIEnv*, jclass, jlong handle, jlong generation) {
  return session(handle) && generation > 0 && session(handle)->prepare(static_cast<std::uint64_t>(generation));
}
extern "C" JNIEXPORT jint JNICALL TES_JNI(freeBlocks)(JNIEnv*, jclass, jlong handle, jlong generation) {
  return session(handle) && generation > 0 ? session(handle)->free_blocks(static_cast<std::uint64_t>(generation)) : -1;
}
extern "C" JNIEXPORT jboolean JNICALL TES_JNI(push)(JNIEnv* env, jclass, jlong handle, jlong generation, jshortArray pcm) {
  std::array<jshort, Session::kFrames> block{};
  return session(handle) && generation > 0 && readBlock(env, pcm, block) &&
    session(handle)->push(static_cast<std::uint64_t>(generation), block.data());
}
extern "C" JNIEXPORT jboolean JNICALL TES_JNI(commit)(JNIEnv* env, jclass, jlong handle, jlong generation,
    jfloatArray gains, jboolean ducking, jboolean mic_muted, jboolean soundtrack_muted, jint fade) {
  if (!session(handle) || generation <= 0 || !gains || env->GetArrayLength(gains) != 5 || fade < 0 || fade > 60000) return false;
  std::array<jfloat, 5> g{};
  env->GetFloatArrayRegion(gains, 0, 5, g.data());
  if (env->ExceptionCheck()) return false;
  for (std::size_t i=0;i<g.size();++i) if (!std::isfinite(g[i]) || g[i]<0 || g[i]>(i==0?2.f:1.f)) return false;
  const tes_studio_controls controls{g[0],g[1],g[2],g[3],g[4],ducking!=0,mic_muted!=0,soundtrack_muted!=0};
  return session(handle)->commit(static_cast<std::uint64_t>(generation), controls, static_cast<unsigned>(fade));
}
extern "C" JNIEXPORT void JNICALL TES_JNI(cancel)(JNIEnv*, jclass, jlong handle, jlong generation) {
  if (session(handle) && generation > 0) session(handle)->cancel(static_cast<std::uint64_t>(generation));
}
extern "C" JNIEXPORT jboolean JNICALL TES_JNI(render)(JNIEnv* env, jclass, jlong handle, jshortArray mic, jshortArray output) {
  if (!session(handle) || !output || env->GetArrayLength(output) != static_cast<jsize>(Session::kFrames)) return false;
  std::array<jshort, Session::kFrames> input{}, out{};
  if (!readBlock(env, mic, input) || !session(handle)->render(input.data(), out.data())) return false;
  env->SetShortArrayRegion(output, 0, static_cast<jsize>(out.size()), out.data());
  return !env->ExceptionCheck();
}
