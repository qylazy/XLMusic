#include "lyrics_host.h"
#include "lyrics_layout.h"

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
constexpr int kHover = 2;
constexpr wchar_t kSettings[] = L"Software\\Xinglan\\XLMusic";

float Unit(float n) { return std::clamp(n, 0.0f, 1.0f); }
using overlay::Smooth;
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
           float progress = -1, bool scroll = false, float minimumFit = 1,
           float scrollRatio = -1) {
  if (box.Width <= 0 || label.empty() || color.GetAlpha() == 0) return;
  StringFormat style(StringFormat::GenericTypographic());
  style.SetFormatFlags(StringFormatFlagsNoWrap);
  style.SetAlignment(alignment);
  style.SetLineAlignment(StringAlignmentCenter);
  style.SetTrimming(StringTrimmingEllipsisCharacter);
  FontFamily family(L"Microsoft YaHei UI");
  auto face = family.IsAvailable() ? &family : FontFamily::GenericSansSerif();
  const auto weight = bold ? FontStyleBold : FontStyleRegular;
  Font font(face, size, weight, UnitPixel);
  const auto length = static_cast<int>(min(label.size(), size_t{2048}));
  auto saved = g.Save();
  g.SetClip(box);
  RectF bounds;
  g.MeasureString(label.c_str(), length, &font, PointF(0, 0), &style, &bounds);
  float width = bounds.Width;
  const float fit = width > 0 ? std::clamp((box.Width - 6) / width, minimumFit, 1.f) : 1;
  std::unique_ptr<Font> smaller;
  if (fit < 1) {
    smaller = std::make_unique<Font>(face, size * fit, weight, UnitPixel);
    width *= fit;
  }
  auto used = smaller ? smaller.get() : &font;
  if (scroll && width > box.Width) {
    const float overflow = width - box.Width;
    const float t = scrollRatio >= 0 ? scrollRatio : progress;
    box.X -= Unit((t - 0.08f) / 0.84f) * overflow;
    box.Width = width + 2;
    alignment = StringAlignmentNear;
    style.SetAlignment(StringAlignmentNear);
  }
  SolidBrush text(color);
  SolidBrush muted(Ink(color.GetValue(), .56f * color.GetAlpha() / 255));
  g.DrawString(label.c_str(), length, used, box, &style, progress < 0 ? &text : &muted);
  if (progress > 0) {
    width = min(box.Width, width);
    const auto offset = alignment == StringAlignmentNear  ? 0
                        : alignment == StringAlignmentFar ? box.Width - width
                                                          : (box.Width - width) / 2;
    g.SetClip(
        RectF(box.X + max(0.f, offset - 1), box.Y, width * Unit(progress) + 2, box.Height),
        CombineModeIntersect);
    g.DrawString(label.c_str(), length, used, box, &style, &text);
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
  bool pinned = false, expanded = false, reduced = false, bilingual = false;
  bool resizing = false;
  float scrub = -1;
  overlay::Expansion motion;
  overlay::DesktopSize desktopSize, resizeStart;
  POINT resizePoint{};
  bool info = true, locked = false, attached = false;
  bool use_desktop = false, use_island = false;
  int64_t position = 0, duration = 0;
  ULONGLONG anchor = 0;
  float opacity = .72f, font = 28;
  unsigned color = 0xf4e8d4;
  StringAlignment alignment = StringAlignmentNear;
  IStream* stream = nullptr;
  std::unique_ptr<Bitmap> cover;
  UINT interval = 0;
  int desktopLine = -2;
  int64_t desktopTime = -1;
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
    pinned = expanded = resizing = false;
    scrub = -1;
    motion = {};
  }

  overlay::Island Layout() const { return {motion.phase, bilingual}; }
  static bool OnGrip(const Window& panel, LPARAM point) {
    return static_cast<float>(GET_X_LPARAM(point)) >= (panel.width - 32) * panel.scale &&
           static_cast<float>(GET_Y_LPARAM(point)) >= (panel.height - 32) * panel.scale;
  }

  void SaveDesktop() {
    if (verify || !desktop.handle || !desktop.moved) return;
    RECT bounds{};
    if (!GetWindowRect(desktop.handle, &bounds)) return;
    const LONG layout[] = {bounds.left, bounds.top, Pixel(desktopSize.width),
                           Pixel(desktopSize.height)};
    RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"DesktopLyrics", REG_BINARY, layout,
                    sizeof(layout));
  }

  void RestoreDesktop() {
    desktop.moved = false;
    if (verify) return;
    LONG layout[4]{};
    DWORD bytes = sizeof(layout);
    if (RegGetValueW(HKEY_CURRENT_USER, kSettings, L"DesktopLyrics", RRF_RT_REG_BINARY,
                     nullptr, layout, &bytes) != ERROR_SUCCESS ||
        bytes != sizeof(layout))
      return;
    desktopSize.Resize(static_cast<float>(layout[2]), static_cast<float>(layout[3]));
    if (!MonitorFromPoint({layout[0], layout[1]}, MONITOR_DEFAULTTONULL)) return;
    desktop.moved = SetWindowPos(desktop.handle, nullptr, layout[0], layout[1], 0, 0,
                                 SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOZORDER) != FALSE;
  }

  void Hover(bool inside) {
    island.mouse = inside;
    KillTimer(island.handle, kHover);
    if (!pinned && expanded != inside && scrub < 0)
      SetTimer(island.handle, kHover, inside ? 160 : 650, nullptr);
  }

  void Drag(Window& panel, LPARAM point) {
    if (panel.island && scrub >= 0) {
      scrub = Layout().Fraction(static_cast<float>(GET_X_LPARAM(point)) / panel.scale);
      Render();
    } else if (!panel.island && resizing && !locked) {
      POINT cursor{};
      if (!GetCursorPos(&cursor)) return;
      desktopSize.Resize(
          resizeStart.width + static_cast<float>(cursor.x - resizePoint.x) / panel.scale,
          resizeStart.height + static_cast<float>(cursor.y - resizePoint.y) / panel.scale);
      Render(true);
    }
  }

  void EndDrag(Window& panel, bool commit) {
    if (panel.island && scrub >= 0) {
      const auto target =
          static_cast<int64_t>(std::llround(scrub * static_cast<double>(duration)));
      scrub = -1;
      if (commit && duration > 0 && !verify) {
        Send(channel, "control",
             Value(Map{{Value("action"), Value("seek")},
                       {Value("positionMs"), Value(target)}}));
      }
      Hover(panel.mouse);
    } else if (!panel.island && resizing) {
      resizing = false;
      if (commit)
        SaveDesktop();
      else
        desktopSize = resizeStart;
    } else
      return;
    if (GetCapture() == panel.handle) ReleaseCapture();
    if (active) Render(true);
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
        if (wp == kHover && panel->island) {
          KillTimer(hwnd, kHover);
          if (!self->pinned && self->scrub < 0) {
            self->expanded = panel->mouse;
            self->Render();
          }
        }
        return 0;
      case WM_MOUSEMOVE:
        if (panel->island && !panel->mouse) {
          self->Hover(true);
          TRACKMOUSEEVENT evt{sizeof(evt), TME_LEAVE, hwnd, 0};
          TrackMouseEvent(&evt);
        }
        if (GetCapture() == hwnd) self->Drag(*panel, lp);
        if (!panel->island && !self->locked && (self->resizing || OnGrip(*panel, lp)))
          SetCursor(LoadCursorW(nullptr, IDC_SIZENWSE));
        return 0;
      case WM_MOUSELEAVE:
        if (panel->island) self->Hover(false);
        return 0;
      case WM_LBUTTONDOWN:
        if (panel->island) {
          self->Click(static_cast<float>(GET_X_LPARAM(lp)) / panel->scale,
                      static_cast<float>(GET_Y_LPARAM(lp)) / panel->scale);
        } else if (!self->locked) {
          panel->moved = true;
          if (OnGrip(*panel, lp) && GetCursorPos(&self->resizePoint)) {
            self->resizeStart = self->desktopSize;
            SetCapture(hwnd);
            self->resizing = GetCapture() == hwnd;
          } else {
            ReleaseCapture();
            SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          }
        }
        return 0;
      case WM_LBUTTONUP:
        if (GetCapture() == hwnd) self->Drag(*panel, lp);
        self->EndDrag(*panel, true);
        return 0;
      case WM_CAPTURECHANGED:
      case WM_CANCELMODE:
        self->EndDrag(*panel, false);
        break;
      case WM_EXITSIZEMOVE:
        if (!panel->island) {
          self->Render(true);
          self->SaveDesktop();
        }
        break;
      case WM_DISPLAYCHANGE:
        self->Render(true);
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
    if (!panel.island) RestoreDesktop();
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
    if ((!use_desktop || locked) && resizing) EndDrag(desktop, false);
    if (scrub >= 0) EndDrag(island, false);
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
    bilingual = false;
    if (auto entries = std::get_if<List>(Find(args, "lines"))) {
      lines.reserve(entries->size());
      for (const auto& raw : *entries) {
        Line line{Number(&raw, "startMs"),
                  Number(&raw, "endMs"),
                  Wide(Text(&raw, "text")),
                  Wide(Text(&raw, "translation")),
                  {}};
        if (!line.subtitle.empty()) bilingual = true;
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
      KillTimer(island.handle, kHover);
      pinned = island.mouse = expanded = false;
      motion = {};
    }
    desktopLine = -2;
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
    KillTimer(island.handle, kHover);
    if (motion.phase < 1) {
      expanded = true;
    } else if (y < 43 && x > island.width - 37) {
      expanded = pinned = false;
    } else if (y < 43 && x > island.width - 70) {
      pinned = !pinned;
    } else if (duration > 0 && Layout().CanScrub(x, y)) {
      SetCapture(island.handle);
      if (GetCapture() == island.handle) scrub = Layout().Fraction(x);
    } else if (std::abs(y - (island.height - 62)) <= 23) {
      const float dx = x - (island.width / 2 + 90);
      if (std::abs(dx) <= 22 || std::abs(std::abs(dx) - 67) <= 17) {
        Send(channel, "control",
             Value(Map{{Value("action"), Value(dx < -25  ? "previous"
                                               : dx > 25 ? "next"
                                                         : "toggle")}}));
      }
    }
    Render();
  }

  std::wstring Context(int i) const {
    return i >= 0 && static_cast<size_t>(i) < lines.size()
               ? lines[static_cast<size_t>(i)].text
               : L"";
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
    const auto white = Ink(0xffffff, .76f * fade);
    const auto primary = Ink(0xffffff, .95f * fade);
    SolidBrush control(Ink(0xffffff, .09f * fade));
    g.FillEllipse(&control, x - 22, y - 22, 44.f, 44.f);
    auto arrow = [&](float cx, float direction, Color fill) {
      SolidBrush brush(fill);
      PointF pts[] = {
          {cx - 5 * direction, y - 8}, {cx + 7 * direction, y}, {cx - 5 * direction, y + 8}};
      g.FillPolygon(&brush, pts, 3);
    };
    for (float side : {-1.f, 1.f}) {
      arrow(x + 67 * side, side, white);
      Shape(g, white, RectF(x + 75 * side - 1.3f, y - 8, 2.6f, 16), 1.2f);
    }
    if (playing) {
      Shape(g, primary, RectF(x - 6, y - 8, 4, 16), 1);
      Shape(g, primary, RectF(x + 2, y - 8, 4, 16), 1);
    } else
      arrow(x, 1, primary);
  }
  void ContextLine(Graphics& g, int i, float x, float y, float fade) const {
    if (i < 0 || static_cast<size_t>(i) >= lines.size()) return;
    const auto& row = lines[static_cast<size_t>(i)];
    const auto pending = Ink(0xffffff, .56f * fade);
    const bool sub = !row.subtitle.empty();
    Label(g, row.text, {x - 154, y - (sub ? 18.f : 11.f), 308, 22}, 15, pending,
          StringAlignmentCenter, false, -1, false, .58f);
    if (sub)
      Label(g, row.subtitle.substr(0, row.subtitle.find(L'\n')), {x - 154, y + 2, 308, 14},
            10, pending, StringAlignmentCenter, false, -1, false, .58f);
  }

  void DrawIsland(Graphics& g, const Line& line, int index, int64_t time) {
    const auto metrics = Layout();
    const float w = metrics.Width(), h = metrics.Height(), t = metrics.phase;
    const float fade = Smooth((t - .45f) / .55f);
    const float right = w / 2 + 90;
    const bool sub = !line.subtitle.empty();
    const float center = bilingual ? 91.f : 75.f;
    const float gap = bilingual ? 50.f : 28.f;
    const float side = Mix(28, 112, t);
    Shape(g, Ink(0x000000, 1), RectF(0, 0, w, h), 20, attached);
    Artwork(g, RectF(Mix(28, 96, t) - side / 2, Mix(20, 72, t) - side / 2, side, side));
    if (fade > 0) {
      // Layout expanded details at full size and slide them in with the
      // surface. The active line, clock and cover stay on their own paths.
      auto saved = g.Save();
      const float full = bilingual ? 236.f : 200.f;
      const float fit = min(w / 520, h / full);
      g.TranslateTransform((w - 520 * fit) / 2, 0);
      g.ScaleTransform(fit, fit);
      Label(g, title, {16, 127, 160, 18}, 12, Ink(0xffffff, .94f * fade),
            StringAlignmentCenter, true);
      Label(g, artist, {16, 146, 160, 16}, 11, Ink(0xffffff, .50f * fade));
      ContextLine(g, index - 1, 350, center - gap, fade);
      ContextLine(g, index + 1, 350, center + gap, fade);
      if (sub) {
        auto text = line.subtitle;
        std::replace(text.begin(), text.end(), L'\n', L' ');
        Label(g, text, {196, center + 3, 308, 20}, 11, Ink(0xffffff, .72f * fade),
              StringAlignmentCenter, false, -1, false, .58f);
      }
      // Simple vector glyphs avoid dependence on SF Symbols or emoji fonts.
      Pen glyph(Ink(0xffffff, .78f * fade), 1.6f);
      g.DrawLine(&glyph, 491.f, 27.f, 496.f, 22.f);
      g.DrawLine(&glyph, 496.f, 22.f, 501.f, 27.f);
      PointF pin[] = {{465, 18}, {473, 18}, {472, 23}, {475, 27}, {463, 27}, {466, 23}};
      if (pinned) {
        SolidBrush fill(Ink(0xffffff, .78f * fade));
        g.FillPolygon(&fill, pin, 6);
      }
      g.DrawPolygon(&glyph, pin, 6);
      g.DrawLine(&glyph, 469.f, 27.f, 469.f, 32.f);
      Transport(g, 350, full - 62, fade);
      g.Restore(saved);
    }
    if (t < 1) {
      const auto alpha = (1 - Smooth(t / .95f)) * (playing ? 1.f : .55f);
      for (unsigned i = 0; i < 5; ++i) {
        const float bar = overlay::Rhythm(i, playing && !reduced ? time : 0);
        Shape(g, Ink(0xffffff, alpha),
              {w - 37.5f + static_cast<float>(i) * 5.1f, 20 - bar / 2, 2.6f, bar}, 1.3f);
      }
    }
    const float extent = Mix(w - 154, w - 212, t);
    const float x = Mix(w / 2 - 25, right, t);
    const float y = Mix(19, center - (sub ? 9.f : 0.f), t);
    const float fraction = scrub >= 0 ? scrub
                           : duration
                               ? Unit(static_cast<float>(time) / static_cast<float>(duration))
                               : 0;
    const auto clock =
        scrub >= 0 ? static_cast<int64_t>(std::llround(scrub * static_cast<double>(duration)))
                   : time;
    const auto scroll = line.end > line.start
                            ? Unit(static_cast<float>(time - line.start) /
                                   static_cast<float>(line.end - line.start))
                            : Unit(static_cast<float>(time) / 12000);
    Label(g, line.text.empty() ? title : line.text, {x - extent / 2, y - 14, extent, 28},
          Mix(14, 20, t), Ink(0xffffff, 1), StringAlignmentCenter, true,
          words && !line.text.empty() ? line.Progress(time) : -1, !reduced, Mix(1, .58f, t),
          scroll);
    const float rail = metrics.Rail();
    const float clockX = Mix(w - 70, 38, Smooth(t / .82f));
    const float clockY = rail - Mix(15, 0, t) - 4 * std::sin(3.14159265f * t);
    Label(g, Clock(clock), {clockX - 22, clockY - 11, 44, 22}, Mix(11, 10, t),
          Ink(0xffffff, .78f));
    if (fade > 0)
      Label(g, Clock(duration), {w - 60, rail - 11, 44, 22}, 10, Ink(0xffffff, .78f * fade));
    const float left = metrics.Start(), width = metrics.End() - left, stroke = 2 + t;
    Shape(g, Ink(0xffffff, .2f * t), {left, rail - stroke / 2, width, stroke}, stroke / 2);
    if (fraction > 0) {
      LinearGradientBrush gradient(PointF(left, rail), PointF(metrics.End(), rail),
                                   Ink(0x42dbfa, 1), Ink(0xad6efa, 1));
      g.FillRectangle(&gradient, left, rail - stroke / 2, width * fraction, stroke);
      Shape(g, Ink(0xffffff, .90f * t), {left, rail - stroke / 2, width * fraction, stroke},
            stroke / 2);
    }
    if (t > 0) {
      const float knob = scrub >= 0 ? 11.f : 9.f;
      SolidBrush brush(Ink(0xffffff, t));
      g.FillEllipse(&brush, left + (width - knob) * fraction, rail - knob / 2, knob, knob);
    }
  }

  void DrawDesktop(Graphics& g, const Line& line, int index, int64_t time) {
    const auto w = desktop.width, h = desktop.height;
    Shape(g, Ink(0, opacity), {0, 0, w, h}, 22);
    const auto metadata = artist.empty() ? title : title + L" · " + artist;
    const bool showInfo = info && !line.text.empty();
    if (showInfo) {
      Label(g, metadata, {20, 15, w - 40, 20}, 12, Ink(0xafa79c, 1), alignment);
    }
    const bool tall = h > font * 5 + 62;
    const bool above = tall && !Context(index - 1).empty();
    const bool below =
        (tall || (line.subtitle.empty() && h > font * 3 + 40)) && !Context(index + 1).empty();
    const bool sub = !line.subtitle.empty();
    const auto split = line.subtitle.find(L'\n');
    const bool two = split != std::wstring::npos;
    const float top = showInfo ? 38.f : 14.f, space = max(1.f, h - top - 16);
    const float units =
        1.45f + (above ? 1.47f : 0) + (below ? 1.47f : 0) + (sub ? (two ? 2.22f : 1.32f) : 0);
    const float scale = min(font, space / units);
    float y = top + (space - scale * units) / 2;
    if (above) {
      Label(g, Context(index - 1), {20, y, w - 40, scale * 1.05f}, scale * .78f,
            Ink(0xd5cec3, .58f), alignment);
      y += scale * 1.47f;
    }
    Label(g, line.text.empty() ? metadata : line.text, {20, y, w - 40, scale * 1.45f}, scale,
          Ink(color, 1), alignment, true,
          words && !line.text.empty() ? line.Progress(time) : -1, !reduced, .45f);
    y += scale * 1.45f;
    if (sub) {
      y += .42f * scale;
      for (int i = 0; i < (two ? 2 : 1); i++) {
        const auto text =
            i == 0 ? line.subtitle.substr(0, split) : line.subtitle.substr(split + 1);
        Label(g, text, {20, y, w - 40, scale * .9f}, scale * .65f, Ink(0xd5cec3, 1),
              alignment, false, -1, false, .65f);
        y += scale * .9f;
      }
    }
    if (below)
      Label(g, Context(index + 1), {20, y + scale * .42f, w - 40, scale * 1.05f},
            scale * .78f, Ink(0xd5cec3, .75f), alignment);
    if (!locked) {
      Pen grip(Ink(0xffffff, .58f), 1.4f);
      g.DrawLine(&grip, w - 24, h - 13, w - 13, h - 24);
      g.DrawLine(&grip, w - 19, h - 12, w - 12, h - 19);
    }
  }

  bool Paint(Window& panel, const Line& line, int index, int64_t time) {
    const auto monitor =
        MonitorFromWindow(panel.moved ? panel.handle : parent, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info_rect{sizeof(MONITORINFO)};
    if (!GetMonitorInfoW(monitor, &info_rect)) return false;
    const auto area = info_rect.rcWork;
    const float dpi =
        static_cast<float>(GetDpiForWindow(panel.moved ? panel.handle : parent)) / 96;
    if (panel.island) {
      panel.width = Layout().Width();
      panel.height = Layout().Height();
    } else {
      panel.width =
          min(desktopSize.width, static_cast<float>(area.right - area.left) / max(dpi, .5f));
      panel.height =
          min(desktopSize.height, static_cast<float>(area.bottom - area.top) / max(dpi, .5f));
    }
    panel.scale = min({max(.5f, dpi), 8192.f / panel.width, 4096.f / panel.height,
                       static_cast<float>(area.right - area.left) / panel.width,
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
      origin.y = area.top + (attached ? 0 : Pixel(20 * panel.scale));
    } else {
      origin.x = max(area.left, area.right - w - Pixel(24 * panel.scale));
      origin.y = max(area.top, area.bottom - h - Pixel(24 * panel.scale));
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

  // Exercise the real layered windows only in the offline verification
  // process. No input synthesis, registry writes, or visible UI.
  bool VerifyLayout() {
    if (!verify || !active || !use_desktop || !use_island || !bilingual || !desktop.handle ||
        !island.handle || IsWindowVisible(desktop.handle) || IsWindowVisible(island.handle) ||
        lines.empty() || !desktop.surface.data || !island.surface.data ||
        island.height != 40 || island.width != 370)
      return false;
    const auto initial = desktopSize;
    const bool previous = reduced;
    reduced = expanded = true;
    desktopSize.Resize(100, 50);
    if (!Render(true) || island.width != 520 || island.height != 236 ||
        desktopSize.width != 260 || desktopSize.height != 110)
      return false;
    const auto layout = Layout();
    if (!layout.CanScrub(260, layout.Rail()) || layout.CanScrub(20, layout.Rail()) ||
        layout.Fraction(260) != .5f || layout.Fraction(-1) != 0 || layout.Fraction(700) != 1)
      return false;
    scrub = .5f;
    if (!Render()) return false;
    scrub = -1;
    expanded = false;
    desktopSize = initial;
    if (!Render(true) || island.height != 40 || interval != 0) return false;
    reduced = previous;
    overlay::Expansion sample;
    sample.Update(0, true, false);
    sample.Update(210, true, false);
    if (sample.phase != .5f) return false;
    sample.Update(210, false, false);
    if (sample.phase != .5f) return false;
    sample.Update(630, false, false);
    return sample.phase == 0 && !sample.moving() && !IsWindowVisible(island.handle) &&
           !IsWindowVisible(desktop.handle);
  }

  bool Render(bool forceDesktop = false) {
    if (!active) return true;
    const auto now = GetTickCount64();
    motion.Update(now, use_island && (expanded || pinned || scrub >= 0), reduced);
    const auto time =
        position + (playing ? static_cast<int64_t>(min<ULONGLONG>(now - anchor, 1000)) : 0);
    auto it =
        std::upper_bound(lines.begin(), lines.end(), time,
                         [](int64_t value, const Line& line) { return value < line.start; });
    const int index = static_cast<int>(it - lines.begin()) - 1;
    const Line empty{};
    const auto& line = index >= 0 ? lines[static_cast<size_t>(index)] : empty;
    // Hovering or scrubbing the island must not redraw a paused or otherwise
    // unchanged desktop bitmap. Only the swept line needs sub-line updates.
    const auto highlight = words && !line.text.empty() ? min(time, line.end) : 0;
    if (use_desktop && (forceDesktop || index != desktopLine || highlight != desktopTime)) {
      if (!Paint(desktop, line, index, time)) return false;
      desktopLine = index;
      desktopTime = highlight;
    }
    if (use_island && !Paint(island, line, index, time)) return false;
    const UINT next =
        motion.moving()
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
    else if (method == "verifyLayout" && state_->verify)
      ok = state_->VerifyLayout();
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
