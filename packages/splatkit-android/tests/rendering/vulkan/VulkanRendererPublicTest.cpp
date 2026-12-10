#include <cstdio>
#include "splatkit/engine/SplatEngine.h"
#include "splatkit/rendering/GpuLayout.h"
#include "splatkit/vulkan/VulkanRenderer.h"

int main() {
  constexpr uint32_t kSize = 64;
  auto result = splatkit::VulkanRenderer::create();
  if (!result) {
    std::fprintf(stderr, "%s\n", result.error().message.c_str());
    return 1;
  }
  auto renderer = std::move(result.value());
  auto* surface = renderer.get();
  const splatkit::SplatEngine engine(std::move(renderer));
  // The native test runner has no Android window; exercise the detached lifecycle.
  surface->setWindow(nullptr);
  surface->onSurfaceResized(kSize, kSize);
  if (surface->ready()) {
    std::fprintf(stderr, "FAIL public: ready without a window\n");
    return 1;
  }

  // The memory guard: the backend counts its draw buffers in both frame slots, more than the
  // shared estimate's one set.
  splat::LoadCost cost;
  cost.records = 1000;
  cost.drawCapacity = 1000;
  if (surface->gpuBytes(cost) <= splatkit::gpuWorldBytes(cost)) {
    std::fprintf(stderr, "FAIL public: the backend counts the shared estimate's draw buffers\n");
    return 1;
  }
  std::puts("PASS public: detached lifecycle");
  return 0;
}
