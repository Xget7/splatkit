// The memory guard's reading of /proc/meminfo. Runs with the device tests and on the CI host;
// where the file exists it also reads this system's.
#include <cstdint>
#include <cstdio>
#include <optional>

#include "rendering/vulkan/device/SystemMemory.h"

namespace {

constexpr std::uint64_t kKibibyte = 1024;

// The head of the reference phone's /proc/meminfo: Xiaomi Mi 9, Android 17.
constexpr const char* kMi9 =
    "MemTotal:        5610744 kB\n"
    "MemFree:         2970992 kB\n"
    "MemAvailable:    3661136 kB\n"
    "Buffers:            7988 kB\n"
    "Cached:           929644 kB\n"
    "SwapCached:        18020 kB\n";

}  // namespace

int main() {
  using splatkit::parseMemAvailable;
  int failures = 0;
  const auto check = [&failures](bool ok, const char* what) {
    if (ok) return;
    std::fprintf(stderr, "FAIL system memory: %s\n", what);
    ++failures;
  };
  check(parseMemAvailable(kMi9) == std::optional<std::uint64_t>{3661136 * kKibibyte},
        "reads MemAvailable in bytes");
  check(parseMemAvailable("MemAvailable: 1 kB") == std::optional<std::uint64_t>{kKibibyte},
        "reads a last line without a newline");
  check(!parseMemAvailable("MemTotal: 5610744 kB\nMemFree: 2970992 kB\n"),
        "a kernel without MemAvailable says nothing");
  check(!parseMemAvailable("SwapMemAvailable: 1 kB\n"), "only a line naming MemAvailable counts");
  check(!parseMemAvailable("MemAvailable: kB\n"), "a line without a number says nothing");
  check(!parseMemAvailable("MemAvailable: 3661136 MB\n"), "a unit other than kB says nothing");
  check(!parseMemAvailable("MemAvailable: 18014398509481984 kB\n"),
        "a size past 64 bits of bytes says nothing");

  if (std::FILE* file = std::fopen(splatkit::kMemInfoPath, "r")) {
    std::fclose(file);
    const std::optional<std::uint64_t> available = splatkit::systemAvailableMemory();
    check(available.has_value() && *available > 0, "reads this system's MemAvailable");
    if (available)
      std::printf("MemAvailable here: %llu MiB\n",
                  static_cast<unsigned long long>(*available / (kKibibyte * kKibibyte)));
  } else {
    std::puts("no /proc/meminfo here: skipped reading this system's");
  }

  if (failures != 0) return 1;
  std::puts("PASS system memory: MemAvailable");
  return 0;
}
