cmake_minimum_required(VERSION 3.18)
project(tes_program_audio LANGUAGES CXX)
if(NOT EXISTS "${TES_AUDIO_ROOT}/tour_program_session.cpp")
  message(FATAL_ERROR "Shared source tree native/audio is required")
endif()
add_library(tes_program_audio SHARED program_jni.cpp
  "${TES_AUDIO_ROOT}/tour_program_session.cpp"
  "${TES_AUDIO_ROOT}/studio_pcm_bridge.cpp"
  "${TES_AUDIO_ROOT}/studio_mixer.cpp")
target_include_directories(tes_program_audio PRIVATE "${TES_AUDIO_ROOT}")
target_compile_features(tes_program_audio PRIVATE cxx_std_17)
target_compile_options(tes_program_audio PRIVATE -Wall -Wextra)
