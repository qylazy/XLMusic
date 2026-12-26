#include "lyrics_host.h"

#include <algorithm>
#include <cmath>
#include <cwchar>
#include <shlwapi.h>
#include <windowsx.h>

using std::max;
using std::min;
#include <gdiplus.h>

namespace xl {
namespace {
using namespace Gdiplus;
constexpr wchar_t kClass[] = L"XLMusic.Lyrics.Panel";
constexpr int kClock = 1;

float Unit(float n) { return std::clamp(n, 0.0f, 1.0f); }
float Smooth(float n) {
  n = Unit(n);
  return n * n * (3.0f - 2.0f * n);
}
float Mix(float a, float b, float t) { return a + (b - a) * t; }
int Pixel(float n) { return static_cast<int>(std::lround(n)); }
Color Ink(unsigned rgb, float opacity) {
  return Color((static_cast<unsigned>(Pixel(Unit(opacity) * 255)) << 24) | (rgb & 0xffffff));
}
void Shape(Graphics& g, Color color, RectF rect, float radius, bool flat = false) {
  if (rect.Width <= 0 || rect.Height <= 0) return;
  const float d = min({radius * 2, rect.Width, rect.Height});
  GraphicsPath path;
  if (flat)
    path.AddLine(rect.X, rect.Y, rect.GetRight(), rect.Y);
  else {
    path.AddArc(rect.X, rect.Y, d, d, 180.0f, 90.0f);
    path.AddArc(rect.GetRight() - d, rect.Y, d, d, 270.0f, 90.0f);
  }
  path.AddArc(rect.GetRight() - d, rect.GetBottom() - d, d, d, 0.0f, 90.0f);
  path.AddArc(rect.X, rect.GetBottom() - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
  SolidBrush brush(color);
  g.FillPath(&brush, &path);
}

std::wstring Clock(int64_t ms) {
  auto seconds = max<int64_t>(0, ms) / 1000;
  return std::to_wstring(seconds / 60) + (seconds % 60 < 10 ? L":0" : L":") +
         std::to_wstring(seconds % 60);
}

struct Word {
  int64_t start, end;
  size_t letters;
};
struct Line {
  int64_t start, end;
  std::wstring text, subtitle;
  std::vector<Word> words;

  float Progress(int64_t position) const {
    if (position <= start) return 0;
    if (position >= end || end <= start) return 1;
    if (words.empty())
      return static_cast<float>(position - start) / static_cast<float>(end - start);
    size_t total = 0;
    float lit = 0;
    for (const auto& w : words) {
      total += w.letters;
      lit += static_cast<float>(w.letters) *
             Unit(static_cast<float>(position - w.start) /
                  static_cast<float>(max<int64_t>(1, w.end - w.start)));
    }
    return total ? lit / static_cast<float>(total) : 0;
  }
};

void Label(Graphics& g, const std::wstring& label, RectF box, float size, Color color,
           StringAlignment alignment = StringAlignmentCenter, bool bold = false,
           float progress = -1, bool scroll = false) {
  if (box.Width <= 0 || label.empty() || color.GetAlpha() == 0) return;
  StringFormat style(StringFormat::GenericTypographic());
  style.SetFormatFlags(StringFormatFlagsNoWrap);
  style.SetAlignment(alignment);
  style.SetLineAlignment(StringAlignmentCenter);
  style.SetTrimming(StringTrimmingEllipsisCharacter);
  FontFamily family(L"Microsoft YaHei UI");
  auto face = family.IsAvailable() ? &family : FontFamily::GenericSansSerif();
  Font font(face, size, bold ? FontStyleBold : FontStyleRegular, UnitPixel);
  const auto length = static_cast<int>(min(label.size(), size_t{2048}));
  auto saved = g.Save();
  g.SetClip(box);
  RectF bounds;
  g.MeasureString(label.c_str(), length, &font, PointF(0, 0), &style, &bounds);
  float width = bounds.Width;
  if (scroll && width > box.Width) {
    const float overflow = width - box.Width;
    box.X -= Unit((progress - 0.08f) / 0.84f) * overflow;
    box.Width = width + 2;
    style.SetAlignment(StringAlignmentNear);
  }
  SolidBrush text(color);
  SolidBrush muted(Ink(0xffffff, 0.56f));
  g.DrawString(label.c_str(), length, &font, box, &style, progress < 0 ? &text : &muted);
  if (progress > 0) {
    width = min(box.Width, width);
    const auto offset = alignment == StringAlignmentNear  ? 0
                        : alignment == StringAlignmentFar ? box.Width - width
                                                          : (box.Width - width) / 2;
    g.SetClip(
        RectF(box.X + max(0.f, offset - 1), box.Y, width * Unit(progress) + 2, box.Height),
        CombineModeIntersect);
    g.DrawString(label.c_str(), length, &font, box, &style, &text);
  }
  g.Restore(saved);
}

// A top-down premultiplied DIB is reused until the surface grows. Frames
// never copy a full desktop, and a paused player needs no animation timer.
struct Surface {
  HDC dc = nullptr;
  HBITMAP bitmap = nullptr;
  HGDIOBJ original = nullptr;
  void* data = nullptr;
  int width = 0, height = 0;
  void Release() {
    if (original) SelectObject(dc, original);
    if (bitmap) DeleteObject(bitmap);
    if (dc) DeleteDC(dc);
    original = nullptr;
    bitmap = nullptr;
    dc = nullptr;
    data = nullptr;
    width = height = 0;
  }
  ~Surface() { Release(); }
  bool Prepare(int w, int h) {
    if (w <= 0 || h <= 0 || w > 8192 || h > 4096) return false;
    if (width >= w && height >= h && data) return true;
    Release();
    width = (w + 127) / 128 * 128;
    height = (h + 63) / 64 * 64;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    dc = CreateCompatibleDC(nullptr);
    if (!dc) return false;
    bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &data, nullptr, 0);
    if (!bitmap || !data) return false;
    original = SelectObject(dc, bitmap);
    return true;
  }
};
}  // namespace

struct LyricsHost::State {
  struct Window {
    State* owner;
    bool island;
    HWND handle = nullptr;
    Surface surface;
    bool mouse = false, moved = false;
    float scale = 1, width = 0, height = 0;
    Window(State* state, bool pill) : owner(state), island(pill) {}
  };
  HWND parent;
  Channel& channel;
  bool verify;
  ULONG_PTR token = 0;
  Window desktop{this, false}, island{this, true};
  std::vector<Line> lines;
  std::wstring title, artist;
  bool active = false, playing = false, words = false;
  bool pinned = false, collapsed = false, reduced = false;
  bool info = true, locked = false, attached = false;
  bool use_desktop = false, use_island = false;
  int64_t position = 0, duration = 0;
  ULONGLONG anchor = 0, last = 0;
  float phase = 0, opacity = .72f, font = 28;
  unsigned color = 0xf4e8d4;
  StringAlignment alignment = StringAlignmentNear;
  IStream* stream = nullptr;
  std::unique_ptr<Bitmap> cover;
  UINT interval = 0;
  State(HWND window, Channel& target, bool verification)
      : parent(window), channel(target), verify(verification) {}
  ~State() {
    Stop();
    if (token) GdiplusShutdown(token);
  }

  void ClearArt() {
    cover.reset();
    if (stream) stream->Release();
    stream = nullptr;
  }

  void Stop() {
    active = false;
    for (auto* panel : {&desktop, &island}) {
      if (panel->handle) DestroyWindow(panel->handle);
      panel->handle = nullptr;
      panel->surface.Release();
      panel->mouse = false;
    }
    interval = 0;
    lines.clear();
    ClearArt();
    title.clear();
    artist.clear();
    pinned = collapsed = false;
    phase = 0;
  }

  static LRESULT CALLBACK Procedure(HWND hwnd, UINT message, WPARAM wp, LPARAM lp) {
    if (message == WM_NCCREATE) {
      auto cs = reinterpret_cast<CREATESTRUCTW*>(lp);
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    }
    auto panel = reinterpret_cast<Window*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!panel) return DefWindowProcW(hwnd, message, wp, lp);
    auto self = panel->owner;
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
      case WM_NCHITTEST:
        if (!panel->island && self->locked) return HTTRANSPARENT;
        return HTCLIENT;
      case WM_TIMER:
        if (wp == kClock) self->Render();
        return 0;
      case WM_MOUSEMOVE:
        if (panel->island && !panel->mouse) {
          panel->mouse = true;
          TRACKMOUSEEVENT evt{sizeof(evt), TME_LEAVE, hwnd, 0};
          TrackMouseEvent(&evt);
          self->Render();
        }
        return 0;
      case WM_MOUSELEAVE:
        panel->mouse = false;
        self->collapsed = false;
        self->Render();
        return 0;
      case WM_LBUTTONDOWN:
        if (panel->island) {
          self->Click(static_cast<float>(GET_X_LPARAM(lp)) / panel->scale,
                      static_cast<float>(GET_Y_LPARAM(lp)) / panel->scale);
        } else if (!self->locked) {
          panel->moved = true;
          ReleaseCapture();
          SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
        }
        return 0;
      case WM_DISPLAYCHANGE:
        panel->moved = false;
        self->Render();
        return 0;
      case WM_CLOSE:
        return 0;
    }
    return DefWindowProcW(hwnd, message, wp, lp);
  }

  bool Create(Window& panel) {
    if (panel.handle) return true;
    if (!token) {
      GdiplusStartupInput options;
      if (GdiplusStartup(&token, &options, nullptr) != Ok) return false;
      WNDCLASSW wc{};
      wc.lpfnWndProc = Procedure;
      wc.hInstance = GetModuleHandleW(nullptr);
      wc.lpszClassName = kClass;
      wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
      if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
    }
    panel.handle =
        CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TOPMOST,
                        kClass, L"XLMusic", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr,
                        GetModuleHandleW(nullptr), &panel);
    if (!panel.handle) return false;
    BOOL animate = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0);
    reduced = !animate;
    return true;
  }

  bool Snapshot(const Value* args) {
    const auto style = Find(args, "appearance");
    use_desktop = Flag(Find(style, "desktop"));
    use_island = Flag(Find(style, "island"));
    if (!use_desktop && !use_island) {
      Stop();
      return true;
    }
    if ((use_desktop && !Create(desktop)) || (use_island && !Create(island))) return false;
    info = Flag(Find(style, "info"));
    locked = Flag(Find(style, "locked"));
    attached = Flag(Find(style, "attachToNotch"));
    font = std::clamp(static_cast<float>(Number(style, "size", 28)), 14.f, 64.f);
    opacity = Unit(static_cast<float>(Number(style, "opacity", 72)) / 100);
    color = static_cast<unsigned>(Number(style, "color", 0xf4e8d4));
    auto align = Text(style, "alignment");
    alignment = align == "center"  ? StringAlignmentCenter
                : align == "right" ? StringAlignmentFar
                                   : StringAlignmentNear;
    title = Wide(Text(args, "title"));
    artist = Wide(Text(args, "artist"));
    duration = Number(args, "durationMs");
    words = Flag(Find(args, "showWords"));
    lines.clear();
    if (auto entries = std::get_if<List>(Find(args, "lines"))) {
      lines.reserve(entries->size());
      for (const auto& raw : *entries) {
        Line line{Number(&raw, "startMs"),
                  Number(&raw, "endMs"),
                  Wide(Text(&raw, "text")),
                  Wide(Text(&raw, "translation")),
                  {}};
        if (words) {
          if (auto items = std::get_if<List>(Find(&raw, "words"))) {
            line.words.reserve(items->size());
            for (const auto& item : *items) {
              line.words.push_back({Number(&item, "startMs"), Number(&item, "endMs"),
                                    Wide(Text(&item, "text")).size()});
            }
          }
        }
        lines.emplace_back(std::move(line));
      }
      std::stable_sort(lines.begin(), lines.end(),
                       [](const Line& a, const Line& b) { return a.start < b.start; });
    }
    ClearArt();
    if (auto bytes = std::get_if<Bytes>(Find(args, "cover"));
        bytes && !bytes->empty() && bytes->size() <= 512 * 1024) {
      stream = SHCreateMemStream(bytes->data(), static_cast<UINT>(bytes->size()));
      if (stream) {
        cover.reset(Bitmap::FromStream(stream));
        if (!cover || cover->GetLastStatus() != Ok || cover->GetWidth() > 2048 ||
            cover->GetHeight() > 2048)
          ClearArt();
      }
    }
    if (desktop.handle) {
      const auto flags = GetWindowLongPtrW(desktop.handle, GWL_EXSTYLE);
      SetWindowLongPtrW(desktop.handle, GWL_EXSTYLE,
                        locked ? (flags | WS_EX_TRANSPARENT)
                               : (flags & ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT)));
      if (!use_desktop) ShowWindow(desktop.handle, SW_HIDE);
    }
    if (!use_island && island.handle) {
      ShowWindow(island.handle, SW_HIDE);
      pinned = island.mouse = false;
      phase = 0;
    }
    active = true;
    return SetClock(args);
  }

  bool SetClock(const Value* args) {
    position = Number(args, "positionMs");
    playing = Flag(Find(args, "playing"));
    anchor = GetTickCount64();
    return Render();
  }

  void Click(float x, float y) {
    if (phase < .97f) {
      pinned = true;
      collapsed = false;
    } else if (y < 43 && x > island.width - 57) {
      collapsed = true;
      pinned = false;
    } else if (y < 43 && x > island.width - 90) {
      pinned = !pinned;
    } else if (std::abs(y - (island.height - 24)) < 12 && duration > 0) {
      auto fraction = Unit((x - 60) / (island.width - 120));
      const auto target = static_cast<int64_t>(fraction * static_cast<double>(duration));
      Send(
          channel, "control",
          Value(Map{{Value("action"), Value("seek")}, {Value("positionMs"), Value(target)}}));
    } else if (std::abs(y - (island.height - 62)) <= 23) {
      const float dx = x - (island.width / 2 + 90);
      if (std::abs(dx) <= 72) {
        Send(channel, "control",
             Value(Map{{Value("action"), Value(dx < -25  ? "previous"
                                               : dx > 25 ? "next"
                                                         : "toggle")}}));
      }
    }
    Render();
  }

  std::wstring Context(int i) const {
    return i >= 0 && static_cast<size_t>(i) < lines.size() ? lines[i].text : L"";
  }
  void Artwork(Graphics& g, RectF r) {
    const float d = r.Width * .40f;
    GraphicsPath path;
    path.AddArc(r.X, r.Y, d, d, 180.0f, 90.0f);
    path.AddArc(r.GetRight() - d, r.Y, d, d, 270.0f, 90.0f);
    path.AddArc(r.GetRight() - d, r.GetBottom() - d, d, d, 0.0f, 90.0f);
    path.AddArc(r.X, r.GetBottom() - d, d, d, 90.0f, 90.0f);
    path.CloseFigure();
    auto state = g.Save();
    g.SetClip(&path);
    if (cover) {
      g.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      g.DrawImage(cover.get(), r);
    } else {
      SolidBrush fill(Ink(0x253448, 1));
      g.FillRectangle(&fill, r);
      Label(g, L"♫", r, r.Height * .55f, Ink(0xe9f4ff, .92f));
    }
    g.Restore(state);
  }
  void Transport(Graphics& g, float x, float y, float fade) {
    const auto white = Ink(0xffffff, fade);
    const auto dark = Ink(0x09090a, fade);
    SolidBrush control(white);
    g.FillEllipse(&control, x - 21, y - 21, 42.f, 42.f);
    auto arrow = [&](float cx, float direction, Color fill) {
      SolidBrush brush(fill);
      PointF pts[] = {
          {cx - 5 * direction, y - 8}, {cx + 7 * direction, y}, {cx - 5 * direction, y + 8}};
      g.FillPolygon(&brush, pts, 3);
    };
    for (float side : {-1.f, 1.f}) {
      arrow(x + 48 * side, side, white);
      Shape(g, white, RectF(x + 56 * side - 1.3f, y - 8, 2.6f, 16), 1.2f);
    }
    if (playing) {
      Shape(g, dark, RectF(x - 6, y - 8, 4, 16), 1);
      Shape(g, dark, RectF(x + 2, y - 8, 4, 16), 1);
    } else
      arrow(x, 1, dark);
  }
  void DrawIsland(Graphics& g, const Line& line, int index, int64_t time) {
    const float w = island.width, h = island.height, t = Smooth(phase);
    const float fade = Smooth((t - .45f) / .55f);
    const float right = w / 2 + 90;
    const bool both = !line.subtitle.empty();
    const float center = both ? 91.f : 75.f;
    const float gap = both ? 50.f : 28.f;
    const float pad = Mix(14, 16, t);
    const float side = Mix(28, 112, t);
    Shape(g, Ink(0x000000, 1), RectF(0, 0, w, h), 20, attached);
    Artwork(g, RectF(Mix(28, 96, t) - side / 2, Mix(20, 72, t) - side / 2, side, side));
    if (fade > 0) {
      Label(g, title, {16, 127, 160, 18}, 12, Ink(0xffffff, fade), StringAlignmentCenter,
            true);
      Label(g, artist, {16, 146, 160, 16}, 11, Ink(0xffffff, .64f * fade));
      Label(g, Context(index - 1), {right - 145, center - gap - 12, 290, 24}, 12,
            Ink(0xffffff, .56f * fade));
      Label(g, Context(index + 1), {right - 145, center + gap - 12, 290, 24}, 12,
            Ink(0xffffff, .56f * fade));
      if (both) {
        auto sub = line.subtitle;
        std::replace(sub.begin(), sub.end(), L'\n', L' ');
        Label(g, sub, {right - 148, center + 2, 296, 24}, 11, Ink(0xffffff, .72f * fade));
      }
      Label(g, pinned ? L"●" : L"○", {w - 88, 8, 32, 28}, 16, Ink(0xffffff, fade));
      Label(g, L"⌃", {w - 54, 10, 32, 28}, 17, Ink(0xffffff, fade), StringAlignmentCenter,
            true);
      Transport(g, right, h - 62, fade);
    }
    if (t < 1) {
      for (int i = 0; i < 5; ++i) {
        float bar =
            playing && !reduced
                ? 4 + 13 * std::abs(std::sin(static_cast<float>(time % 10000) / 210.f +
                                             static_cast<float>(i) * 1.22f))
                : 7.f;
        Shape(g, Ink(0xffffff, (1 - t) * .9f),
              {w - 37 + static_cast<float>(i) * 5, 20 - bar / 2, 2.5f, bar}, 1.2f);
      }
    }
    const float extent = Mix(w - 154, w - 212, t);
    const float x = Mix(w / 2 - 25, right, t);
    const float y = Mix(19, center - (both ? 9.f : 0.f), t);
    const float fraction =
        duration ? Unit(static_cast<float>(time) / static_cast<float>(duration)) : 0;
    Label(g, line.text.empty() ? title : line.text, {x - extent / 2, y - 14, extent, 28},
          Mix(14, 17, t), Ink(0xffffff, 1), StringAlignmentCenter, true,
          words && !line.text.empty() ? line.Progress(time) : -1, !reduced);
    const float rail = h - Mix(5, 24, t);
    const float edge = Mix(pad + 19, 60, t);
    const float clockX = Mix(w - 70, 38, Smooth(t / .82f));
    const float clockY = rail - Mix(15, 0, t) - 4 * std::sin(3.14159265f * t);
    Label(g, Clock(time), {clockX - 22, clockY - 11, 44, 22}, Mix(11, 10, t),
          Ink(0xffffff, .78f));
    if (fade > 0)
      Label(g, Clock(duration), {w - 60, rail - 11, 44, 22}, 10, Ink(0xffffff, .78f * fade));
    Shape(g, Ink(0xffffff, .20f), {edge, rail - 1.5f, w - 2 * edge, 3}, 1.5f);
    Shape(g, Ink(0xffffff, .92f), {edge, rail - 1.5f, (w - 2 * edge) * fraction, 3}, 1.5f);
  }

  void DrawDesktop(Graphics& g, const Line& line, int index, int64_t time) {
    const auto w = desktop.width, h = desktop.height;
    Shape(g, Ink(0x0c0e13, opacity), {0, 0, w, h}, 21);
    if (info) {
      Label(g, artist.empty() ? title : title + L" · " + artist, {22, 10, w - 44, 20}, 12,
            Ink(0xddd9d0, .78f), alignment);
    }
    const float top = info ? 37.f : 15.f;
    const float box = font * 1.55f;
    Label(g, line.text.empty() ? title : line.text, {22, top, w - 44, box}, font,
          Ink(color, 1), alignment, true,
          words && !line.text.empty() ? line.Progress(time) : -1, !reduced);
    const bool sub = !line.subtitle.empty();
    std::wstring other = sub ? line.subtitle : Context(index + 1);
    std::replace(other.begin(), other.end(), L'\n', L' ');
    Label(g, other, {22, top + box + 7, w - 44, max(20.f, h - top - box - 27)}, font * .7f,
          Ink(0xffffff, .60f), alignment);
  }

  bool Paint(Window& panel, const Line& line, int index, int64_t time) {
    const auto monitor =
        MonitorFromWindow(panel.moved ? panel.handle : parent, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info_rect{sizeof(MONITORINFO)};
    if (!GetMonitorInfoW(monitor, &info_rect)) return false;
    const auto area = info_rect.rcWork;
    const float dpi = static_cast<float>(GetDpiForWindow(parent)) / 96;
    if (panel.island) {
      panel.width = Mix(370, 520, Smooth(phase));
      panel.height = Mix(40, line.subtitle.empty() ? 200.f : 236.f, Smooth(phase));
    } else {
      panel.width = 760;
      panel.height = max(158.f, 68 + font * 2.5f);
    }
    panel.scale =
        min({max(.5f, dpi), static_cast<float>(area.right - area.left) / panel.width,
             static_cast<float>(area.bottom - area.top) / panel.height});
    const int w = Pixel(panel.width * panel.scale), h = Pixel(panel.height * panel.scale);
    auto& out = panel.surface;
    if (!out.Prepare(w, h)) return false;
    {
      Bitmap bmp(out.width, out.height, out.width * 4, PixelFormat32bppPARGB,
                 static_cast<BYTE*>(out.data));
      Graphics g(&bmp);
      g.Clear(Color(0, 0, 0, 0));
      g.SetSmoothingMode(SmoothingModeAntiAlias);
      g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
      g.ScaleTransform(panel.scale, panel.scale);
      if (panel.island)
        DrawIsland(g, line, index, time);
      else
        DrawDesktop(g, line, index, time);
      if (g.GetLastStatus() != Ok) return false;
    }
    POINT origin{area.left + (area.right - area.left - w) / 2, 0};
    if (panel.moved) {
      RECT frame{};
      GetWindowRect(panel.handle, &frame);
      origin.x = std::clamp(frame.left, area.left, max(area.left, area.right - w));
      origin.y = std::clamp(frame.top, area.top, max(area.top, area.bottom - h));
    } else if (panel.island) {
      origin.y = area.top + (attached ? 0 : Pixel(9 * panel.scale));
    } else {
      origin.y = max(area.top, area.bottom - h - Pixel(54 * panel.scale));
    }
    SIZE size{w, h};
    POINT source{};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    if (!UpdateLayeredWindow(panel.handle, nullptr, &origin, &size, out.dc, &source, 0,
                             &blend, ULW_ALPHA))
      return false;
    if (!verify && !IsWindowVisible(panel.handle))
      ShowWindow(panel.handle, SW_SHOWNOACTIVATE);
    return true;
  }

  bool Render() {
    if (!active) return true;
    const auto now = GetTickCount64();
    const auto elapsed = last ? min<ULONGLONG>(now - last, 40) : 16;
    last = now;
    const float target = use_island && (pinned || (island.mouse && !collapsed)) ? 1.f : 0.f;
    const float step = static_cast<float>(elapsed) / 260;
    phase = reduced ? target : phase + std::clamp(target - phase, -step, step);
    const auto time =
        position + (playing ? static_cast<int64_t>(min<ULONGLONG>(now - anchor, 1000)) : 0);
    auto it =
        std::upper_bound(lines.begin(), lines.end(), time,
                         [](int64_t value, const Line& line) { return value < line.start; });
    const int index = static_cast<int>(it - lines.begin()) - 1;
    const Line empty{};
    const auto& line = index >= 0 ? lines[static_cast<size_t>(index)] : empty;
    if (use_desktop && !Paint(desktop, line, index, time)) return false;
    if (use_island && !Paint(island, line, index, time)) return false;
    const UINT next =
        phase != target
            ? 16u
            : (playing && (use_island || words) && !reduced && !verify ? 40u : 0u);
    if (next != interval) {
      interval = next;
      for (auto* panel : {&desktop, &island}) {
        if (panel->handle) KillTimer(panel->handle, kClock);
      }
      if (next) SetTimer(use_island ? island.handle : desktop.handle, kClock, next, nullptr);
    }
    return true;
  }
};

LyricsHost::LyricsHost(flutter::BinaryMessenger* messenger, HWND parent, bool verification)
    : channel_(messenger, "com.xinglanzhenke.xlmusic/desktop-lyrics", Codec()),
      state_(std::make_unique<State>(parent, channel_, verification)) {
  channel_.SetMethodCallHandler([this](const Call& call, Reply reply) {
    const auto& method = call.method_name();
    bool ok = true;
    if (method == "snapshot")
      ok = state_->Snapshot(call.arguments());
    else if (method == "clock")
      ok = state_->SetClock(call.arguments());
    else if (method == "clear" || method == "close" || method == "hello")
      state_->Stop();
    else
      return reply->NotImplemented();
    if (ok)
      reply->Success();
    else
      reply->Error("render", "Could not draw desktop lyrics");
  });
}

LyricsHost::~LyricsHost() { channel_.SetMethodCallHandler(nullptr); }
}  // namespace xl
