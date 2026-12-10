#include "rendering/vulkan/device/SystemMemory.h"

#include <charconv>
#include <cstdio>
#include <limits>

namespace splatkit {
namespace {

constexpr std::string_view kKey = "MemAvailable:";
constexpr std::string_view kUnit = "kB";
constexpr std::uint64_t kBytesPerKibibyte = 1024;
// MemAvailable is the third line, well inside the first 4 KiB.
constexpr std::size_t kHeadBytes = 4096;

std::string_view trimSpaces(std::string_view text) {
  const std::size_t first = text.find_first_not_of(' ');
  if (first == std::string_view::npos) return {};
  return text.substr(first, text.find_last_not_of(' ') - first + 1);
}

}  // namespace

std::optional<std::uint64_t> parseMemAvailable(std::string_view meminfo) {
  while (!meminfo.empty()) {
    const std::size_t end = meminfo.find('\n');
    std::string_view line = meminfo.substr(0, end);
    meminfo = end == std::string_view::npos ? std::string_view{} : meminfo.substr(end + 1);
    if (line.substr(0, kKey.size()) != kKey) continue;
    line = trimSpaces(line.substr(kKey.size()));
    std::uint64_t kibibytes = 0;
    const auto [unit, error] = std::from_chars(line.data(), line.data() + line.size(), kibibytes);
    if (error != std::errc{} ||
        trimSpaces(line.substr(static_cast<std::size_t>(unit - line.data()))) != kUnit ||
        kibibytes > std::numeric_limits<std::uint64_t>::max() / kBytesPerKibibyte)
      return std::nullopt;
    return kibibytes * kBytesPerKibibyte;
  }
  return std::nullopt;
}

std::optional<std::uint64_t> systemAvailableMemory() {
  std::FILE* file = std::fopen(kMemInfoPath, "r");
  if (file == nullptr) return std::nullopt;
  char head[kHeadBytes];
  const std::size_t size = std::fread(head, 1, sizeof(head), file);
  std::fclose(file);
  return parseMemAvailable(std::string_view(head, size));
}

}  // namespace splatkit
