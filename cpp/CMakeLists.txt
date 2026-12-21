cmake_minimum_required(VERSION 3.24)
project(laya VERSION 0.2.0 LANGUAGES C CXX)
option(LAYA_PORTABLE "Link application dependencies into release executables" OFF)
if(LAYA_PORTABLE)
  include(cmake/Portable.cmake)
endif()
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
# The tokenizer compares UTF-8 literals (the metaspace marker), and MSVC reads
# sources in the system code page by default, which is GBK on a zh-CN Windows
# and turns those literals into a C2001 syntax error. Tell it the truth.
# The switch must not reach nvcc unqualified: nvcc only recognises "-" and "--"
# options, so a bare /utf-8 is parsed as a second INPUT FILE and the build dies
# with "nvcc fatal : A single input file is required for a non-link phase when
# an outputfile is specified". C and C++ get it directly; the CUDA language gets
# it forwarded to the MSVC host compiler instead.
if(MSVC)
  add_compile_options("$<$<COMPILE_LANGUAGE:C,CXX>:/utf-8>")
  add_compile_options("$<$<COMPILE_LANGUAGE:CUDA>:-Xcompiler=/utf-8>")
endif()
option(LAYA_CUDA "Build the NVIDIA CUDA inference backend" ON)
option(LAYA_VULKAN "Build the Vulkan inference backend" OFF)
option(LAYA_COREML "Build the macOS Core ML inference backend" OFF)
if(LAYA_COREML)
  if(NOT APPLE)
    message(FATAL_ERROR "LAYA_COREML is available only on macOS")
  endif()
  if(CMAKE_OSX_DEPLOYMENT_TARGET AND CMAKE_OSX_DEPLOYMENT_TARGET VERSION_LESS "12.0")
    message(FATAL_ERROR "LAYA_COREML requires CMAKE_OSX_DEPLOYMENT_TARGET >= 12.0")
  endif()
  if(NOT CMAKE_OSX_DEPLOYMENT_TARGET)
    set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0" CACHE STRING "Minimum macOS deployment target" FORCE)
  endif()
  if(CMAKE_OSX_ARCHITECTURES)
    list(FIND CMAKE_OSX_ARCHITECTURES arm64 laya_coreml_arm64_index)
    if(laya_coreml_arm64_index EQUAL -1)
      message(FATAL_ERROR "LAYA_COREML requires an arm64 CMAKE_OSX_ARCHITECTURES target")
    endif()
  elseif(NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|arm64e)$")
    message(FATAL_ERROR "LAYA_COREML requires an arm64 target; set CMAKE_OSX_ARCHITECTURES=arm64 when cross-compiling")
  endif()
  enable_language(OBJCXX)
  find_library(LAYA_COREML_FRAMEWORK CoreML REQUIRED)
  find_library(LAYA_FOUNDATION_FRAMEWORK Foundation REQUIRED)
endif()
set(GGML_VULKAN ${LAYA_VULKAN} CACHE BOOL "" FORCE)
set(GGML_CUDA ${LAYA_CUDA} CACHE BOOL "" FORCE)
# A Core ML build does not initialize ggml's standalone Metal or BLAS backends.
# Disable them only for this build mode so other CPU builds retain their
# existing acceleration choices.
if(LAYA_COREML)
  set(GGML_METAL OFF CACHE BOOL "" FORCE)
  set(GGML_BLAS OFF CACHE BOOL "" FORCE)
endif()
set(GGML_CUDA_GRAPHS ON CACHE BOOL "" FORCE)
set(GGML_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
add_subdirectory(third_party/ggml)
if(LAYA_VULKAN)
  include(cmake/VulkanPrecision.cmake)
endif()
if(LAYA_CUDA)
  # One executable has to serve every machine in the fleet, so the default is a
  # fat binary: Maxwell (sm_52), Pascal (sm_60/sm_61), Turing (sm_75), Ampere
  # (sm_86) and Ada (sm_89) get SASS, and compute_52 PTX lets the driver JIT for
  # anything newer without a rebuild. Ship a single architecture only when the
  # deployment machine is fixed, because a cubin compiled for a newer card is
  # silently unusable on an older one ("no kernel image is available").
  if(NOT CMAKE_CUDA_ARCHITECTURES)
    set(CMAKE_CUDA_ARCHITECTURES "52;60;61;75;86;89;52-virtual"
        CACHE STRING "CUDA architectures: SASS targets plus a PTX fallback" FORCE)
  endif()
  message(STATUS "laya CUDA architectures: ${CMAKE_CUDA_ARCHITECTURES}")
  enable_language(CUDA)
  find_package(CUDAToolkit REQUIRED)
  set(laya_cuda_libraries CUDA::cudart CUDA::cublas CUDA::cublasLt)
  if(LAYA_PORTABLE)
    laya_portable_cuda()
  endif()
  # Extend one CUDA dispatcher without editing the pinned dependency checkout.
  set_property(SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/third_party/ggml/src/ggml-cuda/fattn.cu"
    TARGET_DIRECTORY ggml-cuda APPEND PROPERTY COMPILE_DEFINITIONS
    ggml_cuda_flash_attn_ext=ggml_cuda_flash_attn_ext_upstream)
  # Preserve FP32 accumulators and output for half-input cuBLAS products.
  # Every edit below is anchored on one exact snippet and refuses to configure
  # when that anchor is missing or appears twice. A silently skipped patch is
  # how a CUDA build ends up advertising an operator it cannot dispatch, which
  # surfaces only at run time as "Requested backend does not support CUSTOM"
  # while the GPU sits idle.
  set(cuda_source "${CMAKE_CURRENT_SOURCE_DIR}/third_party/ggml/src/ggml-cuda/ggml-cuda.cu")
  file(READ "${cuda_source}" cuda_code)
  # Normalise line endings first, so every anchor below can be written with \n
  # regardless of the checkout's CRLF/LF state.
  string(REPLACE "\r\n" "\n" cuda_code "${cuda_code}")

  function(laya_patch_cuda_once variable search_text replace_text description)
    set(content "${${variable}}")
    string(FIND "${content}" "${search_text}" first_at)
    if(first_at EQUAL -1)
      message(FATAL_ERROR "CUDA patch '${description}': anchor not found in the pinned ggml source")
    endif()
    math(EXPR tail_from "${first_at} + 1")
    string(SUBSTRING "${content}" ${tail_from} -1 tail)
    string(FIND "${tail}" "${search_text}" second_at)
    if(NOT second_at EQUAL -1)
      message(FATAL_ERROR "CUDA patch '${description}': anchor is not unique, the pinned ggml source drifted")
    endif()
    string(REPLACE "${search_text}" "${replace_text}" patched "${content}")
    string(FIND "${patched}" "${replace_text}" applied_at)
    if(applied_at EQUAL -1)
      message(FATAL_ERROR "CUDA patch '${description}': replacement did not apply")
    endif()
    set(${variable} "${patched}" PARENT_SCOPE)
  endfunction()

  set(old_policy "prefer_f32_output = cc == GGML_CUDA_CC_VOLTA || GGML_CUDA_CC_IS_RDNA4(cc) || GGML_CUDA_CC_IS_CDNA(cc);")
  laya_patch_cuda_once(cuda_code "${old_policy}" "prefer_f32_output = true;"
    "FP32 accumulation policy")

  # The capability query must ask the same predicate the dispatcher uses, so the
  # name table stays in one place (src/precision.cu) instead of being duplicated
  # into this patched file.
  laya_patch_cuda_once(cuda_code
    "static bool ggml_cuda_compute_forward("
    "bool laya_cuda_custom(ggml_backend_cuda_context & ctx, ggml_tensor * dst);\nbool laya_cuda_custom_supports(const ggml_tensor * op);\nstatic bool ggml_cuda_compute_forward("
    "custom operator declarations")

  laya_patch_cuda_once(cuda_code
    "        case GGML_OP_CONCAT:\n            ggml_cuda_op_concat(ctx, dst);"
    "        case GGML_OP_CUSTOM:\n            return laya_cuda_custom(ctx, dst);\n        case GGML_OP_CONCAT:\n            ggml_cuda_op_concat(ctx, dst);"
    "custom operator dispatch")

  laya_patch_cuda_once(cuda_code
    "        case GGML_OP_REPEAT_BACK:\n                return op->type == GGML_TYPE_F32 && (op->src[0]->ne[2]*op->src[0]->ne[3]) <= (1 << 15);"
    "        case GGML_OP_REPEAT_BACK:\n                return op->type == GGML_TYPE_F32 && (op->src[0]->ne[2]*op->src[0]->ne[3]) <= (1 << 15);\n        case GGML_OP_CUSTOM:\n            return laya_cuda_custom_supports(op);"
    "custom operator capability query")
  # Rewriting an identical file would bump its timestamp and force a 15+ minute
  # recompile of every architecture at each configure. Only write on a real change.
  set(cuda_generated "${CMAKE_CURRENT_BINARY_DIR}/laya-ggml-cuda.cu")
  set(cuda_regen TRUE)
  if(EXISTS "${cuda_generated}")
    file(READ "${cuda_generated}" cuda_previous)
    if(cuda_previous STREQUAL cuda_code)
      set(cuda_regen FALSE)
    endif()
  endif()
  if(cuda_regen)
    file(WRITE "${cuda_generated}" "${cuda_code}")
  endif()
  get_target_property(cuda_sources ggml-cuda SOURCES)
  list(TRANSFORM cuda_sources REPLACE "^(.*/)?ggml-cuda[.]cu$" "${CMAKE_CURRENT_BINARY_DIR}/laya-ggml-cuda.cu")
  set_property(TARGET ggml-cuda PROPERTY SOURCES "${cuda_sources}")
  # BF16 operator boundaries depend on strict device math. Keep this target
  # separate from the dependency's --use_fast_math compilation flags.
  add_library(laya-cuda-bf16 OBJECT src/bf16.cu)
  target_compile_features(laya-cuda-bf16 PRIVATE cuda_std_17)
  get_target_property(bf16_architectures ggml-cuda CUDA_ARCHITECTURES)
  list(FILTER bf16_architectures EXCLUDE REGEX "^[567][0-9]")
  if(NOT bf16_architectures)
    set(bf16_architectures 80-virtual)
  endif()
  set_target_properties(laya-cuda-bf16 PROPERTIES POSITION_INDEPENDENT_CODE ON CUDA_ARCHITECTURES "${bf16_architectures}")
  target_compile_definitions(laya-cuda-bf16 PRIVATE $<TARGET_PROPERTY:ggml-cuda,COMPILE_DEFINITIONS>)
  target_include_directories(laya-cuda-bf16 PRIVATE $<TARGET_PROPERTY:ggml-cuda,INCLUDE_DIRECTORIES>
    "${CMAKE_CURRENT_SOURCE_DIR}/third_party/ggml/src/ggml-cuda")
  target_link_libraries(laya-cuda-bf16 PRIVATE ${laya_cuda_libraries})
  target_sources(ggml-cuda PRIVATE $<TARGET_OBJECTS:laya-cuda-bf16>)
  target_link_libraries(ggml-cuda PRIVATE ${laya_cuda_libraries})
  # Keep the selected math libraries ahead of another toolkit on the system.
  foreach(library CUDA::cublas CUDA::cublasLt)
    get_target_property(library_path ${library} IMPORTED_LOCATION)
    get_filename_component(library_directory "${library_path}" DIRECTORY)
    set_property(TARGET ggml-cuda APPEND PROPERTY BUILD_RPATH "${library_directory}")
  endforeach()
  target_sources(ggml-cuda PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src/attention.cu" "${CMAKE_CURRENT_SOURCE_DIR}/src/precision.cu")
  target_include_directories(ggml-cuda PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/third_party/ggml/src/ggml-cuda")
endif()
find_package(nlohmann_json 3.11 QUIET)
if(NOT nlohmann_json_FOUND)
  # The LingoFuse bindings in LF/ ship the same single-header library, so a
  # machine without vcpkg can still configure. Version and API are identical.
  if(NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/LF/nlohmann/json.hpp")
    message(FATAL_ERROR "nlohmann_json not found and LF/nlohmann/json.hpp is missing")
  endif()
  add_library(nlohmann_json INTERFACE)
  target_include_directories(nlohmann_json INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/LF")
  add_library(nlohmann_json::nlohmann_json ALIAS nlohmann_json)
  message(STATUS "nlohmann_json: bundled single header (LF/nlohmann/json.hpp)")
endif()
if(LAYA_PORTABLE AND NOT WIN32)
  set(laya_library_suffixes ${CMAKE_FIND_LIBRARY_SUFFIXES})
  set(CMAKE_FIND_LIBRARY_SUFFIXES .a)
endif()
find_package(ICU REQUIRED COMPONENTS uc i18n data)
if(LAYA_PORTABLE AND NOT WIN32)
  set(CMAKE_FIND_LIBRARY_SUFFIXES ${laya_library_suffixes})
endif()
if(LAYA_PORTABLE)
  foreach(component UC I18N DATA)
    if(NOT WIN32 AND NOT ICU_${component}_LIBRARY_RELEASE MATCHES "[.]a$")
      message(FATAL_ERROR "Portable builds need static ICU; use a fresh build directory with static ICU installed")
    endif()
  endforeach()
  add_compile_definitions(U_STATIC_IMPLEMENTATION)
endif()
add_library(laya src/decision.cpp src/precision.cpp src/tokenizer.cpp src/runtime.cpp src/protocol.cpp src/cpu_gemm.cpp)
# ggml's CMakeLists turns BUILD_SHARED_LIBS on, so laya becomes a DLL here too.
# The sources carry no dllexport annotations (they target ELF/Mach-O), so export
# the symbols from the linker side or nothing can link against it on Windows.
if(WIN32)
  set_target_properties(laya PROPERTIES WINDOWS_EXPORT_ALL_SYMBOLS ON)
endif()
target_include_directories(laya PUBLIC include)
target_compile_features(laya PUBLIC cxx_std_20)
target_compile_options(laya PRIVATE $<$<CXX_COMPILER_ID:MSVC>:/W4> $<$<NOT:$<CXX_COMPILER_ID:MSVC>>:-Wall;-Wextra;-Wpedantic>)
# ggml's per-target instruction set flags do not propagate, so the blocked CPU
# GEMM needs the ISA level spelled out or it silently compiles to the scalar
# fallback. Keep this aligned with GGML_AVX2/GGML_AVX512 from the build script.
set(LAYA_CPU_ISA "" CACHE STRING "Instruction set for the laya CPU GEMM (avx2|avx512)")
if(LAYA_CPU_ISA STREQUAL "avx512")
  if(MSVC)
    set_source_files_properties(src/cpu_gemm.cpp PROPERTIES COMPILE_OPTIONS "/arch:AVX512")
  else()
    set_source_files_properties(src/cpu_gemm.cpp PROPERTIES COMPILE_OPTIONS "-mavx512f;-mavx512cd;-mavx512bw;-mavx512dq;-mavx512vl")
  endif()
elseif(LAYA_CPU_ISA STREQUAL "avx2")
  if(MSVC)
    set_source_files_properties(src/cpu_gemm.cpp PROPERTIES COMPILE_OPTIONS "/arch:AVX2")
  else()
    set_source_files_properties(src/cpu_gemm.cpp PROPERTIES COMPILE_OPTIONS "-mavx2;-mfma")
  endif()
endif()
target_link_libraries(laya PUBLIC ggml nlohmann_json::nlohmann_json ICU::i18n ICU::uc ICU::data ${CMAKE_DL_LIBS})
# Optional static OpenBLAS for the CPU linear layers. The archive must be a
# C-only (NO_LAPACK/NOFORTRAN) static library so nothing pulls a Fortran runtime
# or a DLL into the single-file build.
set(LAYA_OPENBLAS_ROOT "" CACHE PATH "Static OpenBLAS prefix containing include/cblas.h and lib/libopenblas.lib")
if(LAYA_OPENBLAS_ROOT)
  message(STATUS "laya: static OpenBLAS from ${LAYA_OPENBLAS_ROOT}")
  target_compile_definitions(laya PRIVATE LAYA_HAVE_OPENBLAS=1)
  target_include_directories(laya PRIVATE "${LAYA_OPENBLAS_ROOT}/include")
  target_link_libraries(laya PUBLIC "${LAYA_OPENBLAS_ROOT}/lib/libopenblas.lib")
  if(MSVC)
    # The archive is built by MinGW, so the MSVC link needs the stack-probe stub
    # and the two MinGW CRT diagnostic helpers it references.
    enable_language(ASM_MASM)
    target_sources(laya PRIVATE src/mingw_chkstk.asm src/openblas_msvc_shim.c)
    set_source_files_properties(src/mingw_chkstk.asm PROPERTIES LANGUAGE ASM_MASM)
  endif()
endif()
if(LAYA_CUDA)
  target_compile_definitions(laya PRIVATE LAYA_CUDA=1)
  target_link_libraries(laya PRIVATE ggml-cuda)
endif()
if(LAYA_VULKAN)
  target_compile_definitions(laya PRIVATE LAYA_VULKAN=1)
  target_link_libraries(laya PRIVATE ggml-vulkan)
endif()
if(LAYA_COREML)
  target_sources(laya PRIVATE src/coreml.mm)
  target_compile_definitions(laya PRIVATE LAYA_COREML=1)
  target_link_libraries(laya PRIVATE "${LAYA_COREML_FRAMEWORK}" "${LAYA_FOUNDATION_FRAMEWORK}")
endif()
add_executable(laya-cli src/main.cpp)
find_package(Threads REQUIRED)
add_library(laya-http STATIC src/http.cpp)
target_include_directories(laya-http PUBLIC include PRIVATE third_party/cpp-httplib)
target_compile_features(laya-http PUBLIC cxx_std_20)
target_compile_options(laya-http PRIVATE $<$<CXX_COMPILER_ID:MSVC>:/W4> $<$<NOT:$<CXX_COMPILER_ID:MSVC>>:-Wall;-Wextra;-Wpedantic>)
target_link_libraries(laya-http PUBLIC nlohmann_json::nlohmann_json Threads::Threads)
target_link_libraries(laya-cli PRIVATE laya laya-http)
include(CTest)
if(BUILD_TESTING)
  # Tests include native C++20 helpers directly; ggml's private language level
  # does not propagate to these executables (MSVC otherwise defaults to C++14).
  set(CMAKE_CXX_STANDARD 20)
  set(CMAKE_CXX_STANDARD_REQUIRED ON)
  if(LAYA_VULKAN)
    add_executable(test-vulkan-spirv tests/vulkan_spirv.cpp)
    target_include_directories(test-vulkan-spirv PRIVATE src)
    add_test(NAME vulkan-spirv COMMAND test-vulkan-spirv)
    add_executable(test-vulkan-bf16-range tests/vulkan_bf16_range.cpp)
    target_include_directories(test-vulkan-bf16-range PRIVATE src)
    target_link_libraries(test-vulkan-bf16-range PRIVATE ggml-base)
    add_test(NAME vulkan-bf16-range COMMAND test-vulkan-bf16-range)
    add_executable(test-vulkan-bf16-range-gpu tests/vulkan_bf16_range_gpu.cpp)
    target_include_directories(test-vulkan-bf16-range-gpu PRIVATE src)
    target_link_libraries(test-vulkan-bf16-range-gpu PRIVATE ggml ggml-vulkan)
    add_test(NAME vulkan-bf16-range-gpu COMMAND test-vulkan-bf16-range-gpu)
    set_tests_properties(vulkan-bf16-range-gpu PROPERTIES SKIP_RETURN_CODE 77)
    add_executable(test-vulkan-bf16-projection tests/vulkan_projection.cpp)
    target_compile_definitions(test-vulkan-bf16-projection PRIVATE LAYA_TEST_BF16=1)
    target_link_libraries(test-vulkan-bf16-projection PRIVATE ggml ggml-vulkan)
    add_test(NAME vulkan-bf16-projection COMMAND test-vulkan-bf16-projection)
    set_tests_properties(vulkan-bf16-projection PROPERTIES SKIP_RETURN_CODE 77)
    add_executable(test-vulkan-projection tests/vulkan_projection.cpp)
    target_link_libraries(test-vulkan-projection PRIVATE ggml ggml-vulkan)
    add_test(NAME vulkan-projection COMMAND test-vulkan-projection)
    set_tests_properties(vulkan-projection PROPERTIES SKIP_RETURN_CODE 77)
    add_executable(test-vulkan-attention tests/vulkan_attention.cpp)
    target_link_libraries(test-vulkan-attention PRIVATE ggml ggml-vulkan)
    add_test(NAME vulkan-attention COMMAND test-vulkan-attention)
    set_tests_properties(vulkan-attention PROPERTIES SKIP_RETURN_CODE 77)
    add_executable(test-vulkan-softmax tests/vulkan_softmax.cpp)
    target_link_libraries(test-vulkan-softmax PRIVATE ggml ggml-vulkan)
    add_test(NAME vulkan-softmax COMMAND test-vulkan-softmax)
    set_tests_properties(vulkan-softmax PROPERTIES SKIP_RETURN_CODE 77)
    add_executable(test-vulkan-precision tests/vulkan_precision.cpp)
    target_link_libraries(test-vulkan-precision PRIVATE ggml ggml-vulkan)
    target_include_directories(test-vulkan-precision PRIVATE src)
    add_test(NAME vulkan-precision COMMAND test-vulkan-precision)
    set_tests_properties(vulkan-precision PROPERTIES SKIP_RETURN_CODE 77)
  endif()
  add_executable(test-http tests/http.cpp)
  target_include_directories(test-http PRIVATE third_party/cpp-httplib)
  target_link_libraries(test-http PRIVATE laya-http)
  add_test(NAME http COMMAND test-http)
  set_tests_properties(http PROPERTIES TIMEOUT 30)
  add_executable(test-decision tests/decision.cpp)
  target_link_libraries(test-decision PRIVATE laya)
  add_test(NAME decision COMMAND test-decision)
  add_executable(test-request-preparation tests/request_preparation.cpp)
  target_link_libraries(test-request-preparation PRIVATE laya)
  foreach(variant english multilingual typed-decisions)
    set(model_dir "${CMAKE_CURRENT_SOURCE_DIR}/models/laya")
    if(NOT variant STREQUAL "english")
      string(APPEND model_dir "/${variant}")
    endif()
    if(EXISTS "${model_dir}/model.safetensors" AND
       EXISTS "${model_dir}/rl_agent_config.json" AND
       EXISTS "${model_dir}/tokenizer/tokenizer.json" AND
       EXISTS "${model_dir}/tokenizer/tokenizer_config.json")
      add_test(NAME request-preparation-${variant} COMMAND test-request-preparation "${model_dir}")
      set_tests_properties(request-preparation-${variant} PROPERTIES TIMEOUT 120 RUN_SERIAL TRUE)
    endif()
  endforeach()
  add_executable(test-tokenizer tests/tokenizer.cpp)
  target_link_libraries(test-tokenizer PRIVATE laya)
  if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/models/laya/tokenizer/tokenizer.json")
    add_test(NAME tokenizer COMMAND test-tokenizer
      "${CMAKE_CURRENT_SOURCE_DIR}/models/laya/tokenizer/tokenizer.json"
      "${CMAKE_CURRENT_SOURCE_DIR}/tests/tokenizer-cases.json")
  endif()
  foreach(variant multilingual typed-decisions)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/models/laya/${variant}/tokenizer/tokenizer.json")
      if(variant STREQUAL "multilingual")
        set(fixtures tokenizer-multilingual.json)
      else()
        set(fixtures tokenizer-cases.json)
      endif()
      add_test(NAME tokenizer-${variant} COMMAND test-tokenizer
        "${CMAKE_CURRENT_SOURCE_DIR}/models/laya/${variant}/tokenizer/tokenizer.json"
        "${CMAKE_CURRENT_SOURCE_DIR}/tests/${fixtures}")
    endif()
  endforeach()
  if(LAYA_CUDA AND LAYA_VULKAN)
    add_executable(test-backend-replay tests/backend_replay.cpp)
    target_link_libraries(test-backend-replay PRIVATE laya)
    foreach(variant english multilingual typed-decisions)
      set(checkpoint "${CMAKE_CURRENT_SOURCE_DIR}/models/laya")
      if(NOT variant STREQUAL "english")
        string(APPEND checkpoint "/${variant}")
      endif()
      if(EXISTS "${checkpoint}/model.safetensors")
        add_test(NAME backend-replay-${variant} COMMAND test-backend-replay "${checkpoint}")
        set_tests_properties(backend-replay-${variant} PROPERTIES TIMEOUT 120 RUN_SERIAL TRUE)
      endif()
    endforeach()
  endif()
  if(LAYA_CUDA)
    add_executable(test-bf16 tests/bf16.cpp)
    target_link_libraries(test-bf16 PRIVATE laya ggml-cuda)
    add_test(NAME bf16 COMMAND test-bf16)
    set_tests_properties(bf16 PROPERTIES SKIP_RETURN_CODE 77)
    add_executable(test-attention tests/attention.cpp)
    target_link_libraries(test-attention PRIVATE ggml ggml-cuda)
    add_test(NAME attention COMMAND test-attention)
    add_executable(test-fused tests/fused.cpp)
    target_link_libraries(test-fused PRIVATE laya ggml-cuda)
    add_test(NAME fused-operations COMMAND test-fused)
    add_executable(test-matmul tests/matmul.cpp)
    target_link_libraries(test-matmul PRIVATE laya ggml-cuda)
    add_test(NAME compensated-matmul COMMAND test-matmul)
  endif()
endif()

# ---------------------------------------------------------------------------
#  laya-lf-service - the LingoFuse IPC front end.
#
#  The Pascal demos in S:\LayaPascal_Demo attach to a service and never start
#  one; this executable is the native answer to the Python service in U:\laya,
#  with the same endpoint (ipc:laya_service), the same nine APIs and the same
#  JSON envelope, so a demo switches between them without a rebuild.
#
#  LingoFuse.c is the explicit-linking wrapper: the runtime itself is loaded
#  from LingoFuse64.dll at run time, which is why the executable stays small
#  and shares the machine-wide DLL with every other LingoFuse program.
# ---------------------------------------------------------------------------
add_library(LingoFuse STATIC LF/LingoFuse.c)
target_include_directories(LingoFuse PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/LF")
set_target_properties(LingoFuse PROPERTIES C_STANDARD 11 C_STANDARD_REQUIRED ON)

add_executable(laya-lf-service src/lf_service.cpp)
target_link_libraries(laya-lf-service PRIVATE laya LingoFuse)
# LAYA_CUDA is a private define of the `laya` target, so this translation unit
# does not inherit it. Without the define a CUDA build still announced
# "cpu only (no CUDA backend compiled in)" as its first log line, which hides
# the real build mode from anyone debugging a run with no GPU load.
if(LAYA_CUDA)
  target_compile_definitions(laya-lf-service PRIVATE LAYA_CUDA=1)
endif()
if (WIN32)
  target_link_libraries(laya-lf-service PRIVATE ws2_32)
endif()
if (MSVC)
  target_compile_options(laya-lf-service PRIVATE /W3 /EHsc)
  target_compile_definitions(laya-lf-service PRIVATE _CRT_SECURE_NO_WARNINGS NOMINMAX)
endif()

# ---------------------------------------------------------------------------
#  Portable Windows builds link ICU statically, so the locale data has to live
#  inside the executable instead of icudt77.dll. The blob is embedded as an
#  RCDATA resource and registered before ICU is first used; see
#  src/icu_static_data.cpp. Pass -DLAYA_ICU_DATA_FILE=<path to icudt77l.dat>.
# ---------------------------------------------------------------------------
set(LAYA_ICU_DATA_FILE "" CACHE FILEPATH "ICU common data (.dat) embedded in laya-lf-service")
if (WIN32 AND LAYA_PORTABLE AND LAYA_ICU_DATA_FILE AND EXISTS "${LAYA_ICU_DATA_FILE}")
  file(TO_CMAKE_PATH "${LAYA_ICU_DATA_FILE}" laya_icu_data_path)
  file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/laya-icudata.rc"
    "ICUDT77L RCDATA \"${laya_icu_data_path}\"\n")
  target_sources(laya-lf-service PRIVATE
    src/icu_static_data.cpp
    "${CMAKE_CURRENT_BINARY_DIR}/laya-icudata.rc")
  target_compile_definitions(laya-lf-service PRIVATE LAYA_STATIC_ICU_DATA=1)
  message(STATUS "laya-lf-service: embedding ICU data ${LAYA_ICU_DATA_FILE}")
endif()

# ---------------------------------------------------------------------------
#  Portable CUDA runtime on Windows. The toolkit only ships import libraries
#  for cuBLAS here (cublas_static.lib does not exist on Windows), so a
#  "single-file" CUDA build still imports cublas64_*.dll and cublasLt64_*.dll.
#  Without them the loader terminates the process with 0xC0000135
#  (STATUS_DLL_NOT_FOUND) before main() runs, which looks exactly like a
#  broken build. Staging them next to the exe keeps the rule "copy the exe
#  directory anywhere and it runs" true for GPU builds as well.
# ---------------------------------------------------------------------------
if (WIN32 AND LAYA_CUDA AND LAYA_PORTABLE)
  foreach(cuda_dll IN ITEMS
      "cublas64_${CUDAToolkit_VERSION_MAJOR}.dll"
      "cublasLt64_${CUDAToolkit_VERSION_MAJOR}.dll")
    set(cuda_dll_path "${CUDAToolkit_BIN_DIR}/${cuda_dll}")
    if (EXISTS "${cuda_dll_path}")
      add_custom_command(TARGET laya-lf-service POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "${cuda_dll_path}"
                "$<TARGET_FILE_DIR:laya-lf-service>/${cuda_dll}"
        COMMENT "laya-lf-service: staging ${cuda_dll} for a portable CUDA run")
    else()
      message(WARNING
        "portable CUDA: ${cuda_dll} not found under ${CUDAToolkit_BIN_DIR}; "
        "the executable will need the CUDA toolkit bin directory on PATH")
    endif()
  endforeach()
endif()
