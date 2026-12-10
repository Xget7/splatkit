# Optimized Vulkan 1.1 module with camera reveal fields, compiled with the pinned NDK.
file(SHA256 "${INPUT}" actual)
set(expected "823bf6548dc71c4e9de8b54967c936ce7952fe6a4792b971a4bd6a239987b055")
if(NOT actual STREQUAL expected)
  message(FATAL_ERROR "Default visibility SPIR-V changed: ${actual}")
endif()
