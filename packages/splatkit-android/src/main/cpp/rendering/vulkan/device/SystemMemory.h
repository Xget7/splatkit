#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

namespace splatkit {

inline constexpr char kMemInfoPath[] = "/proc/meminfo";

// Bytes on the MemAvailable line of /proc/meminfo text: what the kernel estimates new
// allocations can take without swapping. Nullopt when the line is missing or malformed.
std::optional<std::uint64_t> parseMemAvailable(std::string_view meminfo);

// MemAvailable read from /proc/meminfo now; nullopt where it cannot be read. Any thread.
std::optional<std::uint64_t> systemAvailableMemory();

}  // namespace splatkit
