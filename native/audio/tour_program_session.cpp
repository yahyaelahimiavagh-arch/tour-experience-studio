#include "tour_program_session.h"
#include <algorithm>

namespace tes {
TourProgramSession::TourProgramSession() noexcept : studio_(tes_studio_create()) {
  if (studio_) tes_studio_set_controls(studio_, &controls_);
}
TourProgramSession::~TourProgramSession() { tes_studio_destroy(studio_); }

bool TourProgramSession::Deck::push(const int16_t* samples) noexcept {
  if (!samples || count >= kQueueBlocks || generation == 0) return false;
  std::copy_n(samples, kFrames, queue[(read + count) % kQueueBlocks].begin());
  ++count;
  return true;
}
const int16_t* TourProgramSession::Deck::pop() noexcept {
  if (count == 0) return nullptr;
  const auto* block = queue[read].data();
  read = (read + 1) % kQueueBlocks;
  --count;
  return block;
}

bool TourProgramSession::prepare(std::uint64_t generation) noexcept {
  if (!valid() || generation <= epoch_ || fade_blocks_ != 0) return false;
  if (staged_ >= 0) decks_[staged_].clear();
  epoch_ = generation;
  staged_ = current_ == 0 ? 1 : 0;
  decks_[staged_].clear();
  decks_[staged_].generation = generation;
  return true;
}

bool TourProgramSession::push(std::uint64_t generation, const int16_t* samples) noexcept {
  if (!valid() || generation == 0) return false;
  for (auto& deck : decks_) {
    if (deck.generation == generation) return deck.push(samples);
  }
  return false;
}

int TourProgramSession::free_blocks(std::uint64_t generation) const noexcept {
  if (!valid() || generation == 0) return -1;
  for (const auto& deck : decks_) {
    if (deck.generation == generation) return static_cast<int>(kQueueBlocks - deck.count);
  }
  return -1;
}

bool TourProgramSession::commit(std::uint64_t generation, const tes_studio_controls& controls,
                                unsigned duration_ms) noexcept {
  if (!valid() || generation != epoch_ || staged_ < 0 || fade_blocks_ != 0 ||
      controls.soundtrack_muted || duration_ms > 60000 ||
      decks_[staged_].generation != generation ||
      decks_[staged_].count < kPrerollBlocks) return false;
  outgoing_ = current_;
  current_ = staged_;
  staged_ = -1;
  controls_ = controls;
  tes_studio_set_controls(studio_, &controls_);
  if (outgoing_ < 0) {
    // Fade from silence on first cue, not from residual previous deck state.
    tes_studio_crossfade(studio_, current_ == 0 ? 1.0f : 0.0f, 0);
  }
  tes_studio_crossfade(studio_, current_ == 0 ? 0.0f : 1.0f,
                       static_cast<float>(duration_ms));
  fade_blocks_ = (duration_ms + 9) / 10;
  if (fade_blocks_ == 0 && outgoing_ >= 0) {
    decks_[outgoing_].clear();
    outgoing_ = -1;
  }
  return true;
}

void TourProgramSession::cancel(std::uint64_t generation) noexcept {
  if (!valid() || generation < epoch_) return;
  epoch_ = generation;
  for (auto& deck : decks_) deck.clear();
  staged_ = current_ = outgoing_ = -1;
  fade_blocks_ = 0;
  controls_.soundtrack_muted = 1;
  tes_studio_set_controls(studio_, &controls_);
}

void TourProgramSession::stop() noexcept {
  if (closed_) return;
  cancel(epoch_);
  closed_ = true;
}

bool TourProgramSession::render(const int16_t* mic, int16_t* output,
                                tes_studio_meters* meters) noexcept {
  if (!output) { if (valid()) cancel(epoch_); return false; }
  if (!valid() || !mic) {
    // Lack of microphone capture is not permission for a music-only program.
    if (valid()) cancel(epoch_);
    std::fill_n(output, kFrames, static_cast<int16_t>(0));
    if (meters) *meters = {};
    return false;
  }
  const int16_t* frames[2] = {nullptr, nullptr};
  if (current_ >= 0) {
    frames[current_] = decks_[current_].pop();
    if (!frames[current_]) {
      // Underrun fails closed. A late queued frame may not restart music.
      cancel(epoch_);
    } else if (outgoing_ >= 0) {
      frames[outgoing_] = decks_[outgoing_].pop();
      if (!frames[outgoing_]) {
        decks_[outgoing_].clear();
        outgoing_ = -1;
      }
    }
  }
  const bool rendered = tes_studio_process_10ms(studio_, mic, frames[0], frames[1], output, meters) == 0;
  if (fade_blocks_ > 0 && --fade_blocks_ == 0 && outgoing_ >= 0) {
    decks_[outgoing_].clear();
    outgoing_ = -1;
  }
  return rendered;
}
} // namespace tes
