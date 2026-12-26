#ifndef XLMUSIC_LYRICS_LAYOUT_H_
#define XLMUSIC_LYRICS_LAYOUT_H_

#include <algorithm>
#include <cmath>
#include <cstdint>

// Mirrors sdk/desktop-lyrics/LyricsOverlays.swift. All geometry is in
// logical pixels. Hit testing and drawing must use the same rail and knob.
namespace xl::overlay {
inline float Clamp(float value) { return std::clamp(value, 0.f, 1.f); }
inline float Smooth(float value) {
  const float t = Clamp(value);
  return t * t * (3 - 2 * t);
}
inline float Lerp(float a, float b, float t) { return a + (b - a) * t; }

struct DesktopSize {
  float width = 620, height = 300;
  void Resize(float w, float h) {
    width = std::clamp(w, 260.f, 4096.f);
    height = std::clamp(h, 110.f, 2160.f);
  }
};

struct Island {
  float phase;
  bool bilingual;
  float Width() const { return Lerp(370, 520, phase); }
  float Height() const { return Lerp(40, bilingual ? 236.f : 200.f, phase); }
  float Rail() const { return Height() - Lerp(5, 24, phase); }
  float Start() const { return Lerp(42, 70, phase); }
  float End() const { return Width() - Lerp(18, 70, phase); }
  float Fraction(float x) const { return Clamp((x - Start()) / (End() - Start())); }
  bool CanScrub(float x, float y) const {
    return phase >= 1 && x >= Start() && x <= End() && std::abs(y - Rail()) <= 9;
  }
};

struct Expansion {
  float phase = 0, start = 0, target = 0;
  uint64_t since = 0;
  bool moving() const { return phase != target; }
  void Update(uint64_t now, bool expand, bool reduced) {
    float to = expand ? 1.f : 0.f;
    if (to != target) {
      since = now;
      start = phase;
      target = to;
    }
    if (reduced || now - since >= 420)
      phase = target;
    else
      phase = Lerp(start, target, Smooth(static_cast<float>(now - since) / 420));
  }
};

inline float Rhythm(unsigned index, int64_t ms) {
  constexpr float offsets[] = {.45f, .12f, .70f, .28f, .54f};
  constexpr float peaks[] = {12, 18, 21, 17, 12};
  if (index >= 5) return 5;
  const float p = std::fmod(static_cast<float>(ms % 1250) / 1250 + offsets[index], 1.f);
  const float peak = peaks[index];
  if (p < .45f) return Lerp(5, peak, Smooth(p / .45f));
  if (p < .70f) return Lerp(peak, 9, Smooth((p - .45f) / .25f));
  return Lerp(9, 5, Smooth((p - .70f) / .30f));
}
}  // namespace xl::overlay
#endif
