#include "../../native/audio/tour_program_session.h"
#include <array>
#include <cassert>
#include <iostream>

int main() {
  using Session = tes::TourProgramSession;
  std::array<int16_t, Session::kFrames> mic{}, a{}, b{}, out{};
  a.fill(6000);
  b.fill(12000);
  Session session;
  assert(session.valid());
  tes_studio_controls controls{1, 0.7f, 1, 1, 0.22f, 1, 0, 0};
  // Prepared cue is inaudible until exact commit; insufficient prefill rejects.
  assert(session.prepare(1));
  assert(session.push(1, a.data()));
  assert(!session.commit(1, controls, 100));
  for (int i = 1; i < 50; ++i) assert(session.push(1, a.data()));
  assert(!session.push(1, a.data()));
  assert(session.render(mic.data(), out.data()));
  assert(out.back() == 0);
  assert(session.commit(1, controls, 100));
  for (int i = 0; i < 35; ++i) {
    assert(session.render(mic.data(), out.data()));
    assert(session.push(1, a.data()));
  }
  assert(out.back() > 4000);
  // Voice is present and actual program music is ducked.
  mic.fill(4000);
  tes_studio_meters meters{};
  for (int i = 0; i < 25; ++i) {
    assert(session.render(mic.data(), out.data(), &meters));
    assert(session.push(1, a.data()));
  }
  assert(meters.speech_active && meters.duck_envelope < 0.24f);
  assert(out.back() > 4000 && out.back() < 5500);
  // Crossfade to inactive deck, cannot overwrite an audible transition.
  assert(session.prepare(2));
  for (int i = 0; i < 20; ++i) assert(session.push(2, b.data()));
  assert(session.commit(2, controls, 100));
  assert(!session.prepare(3));
  for (int i = 0; i < 10; ++i) assert(session.render(mic.data(), out.data(), &meters));
  assert(meters.deck_b_weight > 0.99f);
  assert(!session.push(1, a.data()));
  // Cancel invalidates staged and active blocks immediately; narration remains.
  assert(session.prepare(3));
  session.cancel(4);
  assert(!session.commit(3, controls, 100));
  assert(!session.push(2, b.data()));
  assert(session.render(mic.data(), out.data(), &meters));
  assert(out.back() >= 3990 && out.back() <= 4010);
  // A stale cancellation cannot kill the next generation.
  assert(session.prepare(5));
  for (int i = 0; i < 3; ++i) assert(session.push(5, a.data()));
  session.cancel(4);
  assert(session.commit(5, controls, 0));
  for (int i = 0; i < 4; ++i) assert(session.render(mic.data(), out.data()));
  assert(!session.push(5, a.data())); // underrun: no automatic resume
  assert(out.back() >= 3990 && out.back() <= 4010);
  assert(session.prepare(6));
  for (int i = 0; i < 3; ++i) assert(session.push(6, a.data()));
  assert(session.commit(6, controls, 0));
  assert(!session.render(nullptr, out.data()));
  assert(out.back() == 0);
  assert(!session.push(6, a.data()));
  session.stop();
  assert(!session.prepare(7));
  assert(!session.render(mic.data(), out.data()));
  assert(out.back() == 0);
  std::cout << "PASS: generation-gated PCM program, prefill, crossfade, ducking, cancellation, underrun and capture stop.\n";
}
