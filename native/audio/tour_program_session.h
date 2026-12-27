#pragma once
#include "studio_pcm_bridge.h"
#include <array>
#include <cstddef>
#include <cstdint>

// Typed PCM16 program source core; this is NOT a WebRTC buffer adapter.
// All methods must be serialized by one native media owner. Producers must
// prefetch file I/O outside the callback and submit blocks at its command
// boundary. No allocation, I/O, waiting or networking occurs in render().
namespace tes {
class TourProgramSession final {
 public:
  static constexpr std::size_t kFrames = 480;
  static constexpr std::size_t kQueueBlocks = 50; // 500 ms per deck
  static constexpr std::size_t kPrerollBlocks = 3;

  TourProgramSession() noexcept;
  ~TourProgramSession();
  TourProgramSession(const TourProgramSession&) = delete;
  TourProgramSession& operator=(const TourProgramSession&) = delete;

  bool valid() const noexcept { return studio_ != nullptr && !closed_; }

  // Stage a new generation only in a silent deck. No audible side effects.
  bool prepare(std::uint64_t generation) noexcept;
  // Exact 480 signed PCM16 samples; false means stale, full or closed.
  // A full queue requires producer backpressure, not dropping source samples.
  bool push(std::uint64_t generation, const int16_t* samples) noexcept;
  // Producer backpressure; -1 means the generation was retired.
  int free_blocks(std::uint64_t generation) const noexcept;
  bool commit(std::uint64_t generation, const tes_studio_controls& controls,
              unsigned duration_ms) noexcept;
  // Silence soundtrack and invalidate old prepared/playing generations.
  void cancel(std::uint64_t generation) noexcept;
  // Permanently close. Subsequent frames are all zero, including microphone.
  void stop() noexcept;
  bool render(const int16_t* mic, int16_t* output, tes_studio_meters* meters = nullptr) noexcept;

 private:
  using Block = std::array<int16_t, kFrames>;
  struct Deck {
    std::array<Block, kQueueBlocks> queue{};
    std::uint64_t generation = 0;
    std::size_t read = 0, count = 0;
    void clear() noexcept { generation = 0; read = count = 0; }
    bool push(const int16_t* samples) noexcept;
    const int16_t* pop() noexcept;
  };
  tes_studio* studio_ = nullptr;
  std::array<Deck, 2> decks_{};
  tes_studio_controls controls_{1.0f, 0.7f, 1.0f, 1.0f, 0.22f, 1, 0, 1};
  std::uint64_t epoch_ = 0;
  int staged_ = -1, current_ = -1, outgoing_ = -1;
  unsigned fade_blocks_ = 0;
  bool closed_ = false;
};
} // namespace tes
