"""Configure freshly generated Flutter Windows runner files for PlanFlow.

Applies:
1. Multi-size transparent Obsidian app icon (app_icon.ico)
2. App executable & metadata names (PlanFlow / PlanFlow.exe)
3. Smart DPI-aware centered startup window (comfortable 3:2 ratio 1220x800,
   automatically clamped to work area and centered on screen)
"""

from pathlib import Path
import re
import shutil

ROOT = Path(__file__).resolve().parent.parent


def patch_icon() -> None:
    src = ROOT / "assets" / "icon" / "app_icon.ico"
    dst = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    if not src.exists():
        raise FileNotFoundError(f"Missing icon file: {src}")
    shutil.copyfile(src, dst)
    print(f"Copied icon -> {dst}")


def patch_cmake() -> None:
    path = ROOT / "windows" / "CMakeLists.txt"
    text = path.read_text(encoding="utf-8")
    updated = re.sub(
        r'set\(BINARY_NAME\s+"[^"]+"\)',
        'set(BINARY_NAME "PlanFlow")',
        text,
        count=1,
    )
    path.write_text(updated, encoding="utf-8")
    print(f"Patched binary name -> {path}")


def patch_runner_rc() -> None:
    path = ROOT / "windows" / "runner" / "Runner.rc"
    text = path.read_text(encoding="utf-8")
    updated = re.sub(
        r'"planflow(\.exe)?"',
        r'"PlanFlow\1"',
        text,
        flags=re.IGNORECASE,
    )
    path.write_text(updated, encoding="utf-8")
    print(f"Patched Runner.rc metadata -> {path}")


def patch_main_cpp() -> None:
    path = ROOT / "windows" / "runner" / "main.cpp"
    text = path.read_text(encoding="utf-8")

    replacement = """  RECT work_area = {0, 0, 1280, 800};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0);
  HDC screen_dc = GetDC(nullptr);
  int dpi_x = screen_dc ? GetDeviceCaps(screen_dc, LOGPIXELSX) : 96;
  if (screen_dc) {
    ReleaseDC(nullptr, screen_dc);
  }
  double scale = dpi_x > 0 ? static_cast<double>(dpi_x) / 96.0 : 1.0;
  int work_left = static_cast<int>(work_area.left / scale);
  int work_top = static_cast<int>(work_area.top / scale);
  int work_w = static_cast<int>((work_area.right - work_area.left) / scale);
  int work_h = static_cast<int>((work_area.bottom - work_area.top) / scale);
  int max_w = static_cast<int>(work_w * 0.86);
  int max_h = static_cast<int>(work_h * 0.88);
  int win_w = max_w < 1220 ? max_w : 1220;
  int win_h = max_h < 800 ? max_h : 800;
  if (win_w < 920 && work_w >= 920) win_w = 920;
  if (win_h < 640 && work_h >= 640) win_h = 640;
  if (win_w < 480) win_w = 480;
  if (win_h < 420) win_h = 420;
  int origin_x = work_left + (work_w - win_w) / 2;
  int origin_y = work_top + (work_h - win_h) / 2;
  if (origin_x < 0) origin_x = 0;
  if (origin_y < 0) origin_y = 0;
  Win32Window::Point origin(
      static_cast<unsigned int>(origin_x),
      static_cast<unsigned int>(origin_y));
  Win32Window::Size size(
      static_cast<unsigned int>(win_w),
      static_cast<unsigned int>(win_h));
  if (!window.Create(L"PlanFlow", origin, size)) {"""

    pattern = re.compile(
        r'  Win32Window::Point origin\([^)]+\);\s*'
        r'Win32Window::Size size\([^)]+\);\s*'
        r'if \(!window\.Create\(L"[^"]+", origin, size\)\) \{',
        re.MULTILINE,
    )
    updated, count = pattern.subn(replacement, text, count=1)
    if count != 1:
        raise RuntimeError(
            "Failed to locate Win32Window origin/size/Create block in main.cpp"
        )
    path.write_text(updated, encoding="utf-8")
    print(f"Patched centered DPI-aware window size -> {path}")


def main() -> None:
    patch_icon()
    patch_cmake()
    patch_runner_rc()
    patch_main_cpp()


if __name__ == "__main__":
    main()
