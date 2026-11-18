//! OSD giữa màn hình khi đổi chế độ Việt/Anh (Windows).
//!
//! Cửa sổ layered, topmost, không nhận focus, bấm xuyên qua, tự tắt sau ~1,2 s.
//! Trước đây module này bắn balloon của notification area — Windows hay ẩn và
//! người dùng bỏ lỡ, nhất là khi đổi bằng `Alt+,` hoặc click tray.
//!
//! Linux/macOS: no-op — UI đã có toast nội bộ.

#[cfg(windows)]
pub fn show(title: &str, body: &str) {
    let title = title.to_owned();
    let body = body.to_owned();
    // Hook/tray có thể đang giữ khoá; vẽ ở thread riêng để không chặn phím.
    std::thread::spawn(move || imp::show_blocking(&title, &body));
}

/// Vẽ OSD ra PNG (chỉ Windows; nền tảng khác trả lỗi).
#[cfg(windows)]
pub fn render_png(path: &std::path::Path, title: &str, body: &str) -> Result<(), String> {
    imp::render_png(path, title, body)
}

#[cfg(not(windows))]
pub fn render_png(_path: &std::path::Path, _title: &str, _body: &str) -> Result<(), String> {
    Err("--osd-dump chỉ dùng trên Windows".into())
}

#[cfg(not(windows))]
pub fn show(_title: &str, _body: &str) {}

#[cfg(windows)]
mod imp {
    use std::cell::RefCell;

    use windows_sys::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
    use windows_sys::Win32::Graphics::Gdi::{
        BeginPaint, CreateFontW, CreateRoundRectRgn, CreateSolidBrush, DeleteObject, DrawTextW, EndPaint,
        FillRect, GetDC, GetDeviceCaps, GetMonitorInfoW, MonitorFromPoint, ReleaseDC, SelectObject,
        SetBkMode, SetTextColor, SetWindowRgn, CLIP_DEFAULT_PRECIS, DEFAULT_CHARSET, DEFAULT_PITCH,
        DT_CENTER, DT_SINGLELINE, DT_VCENTER, FF_DONTCARE, HDC, LOGPIXELSY, MONITORINFO,
        MONITOR_DEFAULTTONEAREST, OUT_DEFAULT_PRECIS, PAINTSTRUCT, TRANSPARENT,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetClientRect, GetCursorPos,
        GetMessageW, PostQuitMessage, RegisterClassW, SetLayeredWindowAttributes, SetTimer, ShowWindow,
        TranslateMessage, CS_HREDRAW, CS_VREDRAW, LWA_ALPHA, MSG, SW_SHOWNOACTIVATE, WM_DESTROY,
        WM_ERASEBKGND, WM_PAINT, WM_PRINTCLIENT, WM_TIMER, WNDCLASSW, WS_EX_LAYERED, WS_EX_NOACTIVATE,
        WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_EX_TRANSPARENT, WS_POPUP,
    };

    thread_local! {
        static OSD_TEXT: RefCell<(String, String)> = const { RefCell::new((String::new(), String::new())) };
    }

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain(std::iter::once(0)).collect()
    }

    /// Tỉ lệ DPI so với 96 (màn 125%/150% vẫn đọc được).
    fn dpi_scale() -> i32 {
        unsafe {
            let dc = GetDC(std::ptr::null_mut());
            if dc.is_null() {
                return 1;
            }
            let dpi = GetDeviceCaps(dc, LOGPIXELSY as i32);
            ReleaseDC(std::ptr::null_mut(), dc);
            if dpi <= 0 {
                1
            } else {
                // 96 → 1, 120/144 → 1, 192 → 2, 288 → 3.
                ((dpi + 48) / 96).clamp(1, 3)
            }
        }
    }

    /// Góc trên-trái để cửa sổ nằm giữa vùng làm việc của màn hình đang dùng.
    fn center_on_active_monitor(width: i32, height: i32) -> (i32, i32) {
        unsafe {
            let mut cursor = POINT { x: 0, y: 0 };
            GetCursorPos(&mut cursor);
            let monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
            let mut info: MONITORINFO = std::mem::zeroed();
            info.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
            if monitor.is_null() || GetMonitorInfoW(monitor, &mut info) == 0 {
                // Không lấy được monitor: giữ cửa sổ ở (0,0), Windows vẫn hiện popup.
                return (0, 0);
            }
            let work = info.rcWork;
            (
                work.left + (work.right - work.left - width) / 2,
                // Hơi cao hơn tâm để không che chỗ đang đọc.
                work.top + (work.bottom - work.top - height) / 2 - height / 4,
            )
        }
    }

    fn draw_text(hdc: *mut std::ffi::c_void, area: &RECT, text: &str, px: i32, weight: i32, color: COLORREF) {
        unsafe {
            let face = wide("Segoe UI");
            let font = CreateFontW(
                -px,
                0,
                0,
                0,
                weight,
                0,
                0,
                0,
                DEFAULT_CHARSET as u32,
                OUT_DEFAULT_PRECIS as u32,
                CLIP_DEFAULT_PRECIS as u32,
                5, // CLEARTYPE_QUALITY
                (DEFAULT_PITCH | FF_DONTCARE) as u32,
                face.as_ptr(),
            );
            if font.is_null() {
                return;
            }
            let old = SelectObject(hdc, font);
            SetBkMode(hdc, TRANSPARENT as i32);
            SetTextColor(hdc, color);
            let mut rect = *area;
            let mut units: Vec<u16> = text.encode_utf16().collect();
            DrawTextW(
                hdc,
                units.as_mut_ptr(),
                units.len() as i32,
                &mut rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE,
            );
            if !old.is_null() {
                SelectObject(hdc, old);
            }
            DeleteObject(font);
        }
    }

    const fn rgb(r: u32, g: u32, b: u32) -> COLORREF {
        r | (g << 8) | (b << 16)
    }

    /// Vẽ toàn bộ nội dung vào `hdc` kích thước `width`x`height`.
    unsafe fn draw_content(hdc: HDC, width: i32, height: i32, title: &str, body: &str) {
        let scale = dpi_scale();
        let area = RECT { left: 0, top: 0, right: width, bottom: height };
        // Nền tối; bo góc do window region lo (PNG tự cắt góc).
        let brush = CreateSolidBrush(rgb(24, 24, 28));
        FillRect(hdc, &area, brush);
        DeleteObject(brush);

        let title_area = RECT { left: 0, top: height / 6, right: width, bottom: height / 2 + 6 * scale };
        draw_text(hdc, &title_area, title, 30 * scale, 600, rgb(250, 250, 250));
        if !body.is_empty() {
            let body_area =
                RECT { left: 0, top: height / 2 + 8 * scale, right: width, bottom: height - height / 8 };
            draw_text(hdc, &body_area, body, 13 * scale, 400, rgb(176, 178, 188));
        }
    }

    unsafe fn paint(hwnd: HWND) {
        let mut ps: PAINTSTRUCT = std::mem::zeroed();
        let hdc = BeginPaint(hwnd, &mut ps);
        if hdc.is_null() {
            return;
        }
        let mut client: RECT = std::mem::zeroed();
        GetClientRect(hwnd, &mut client);
        let (title, body) = OSD_TEXT.with(|cell| cell.borrow().clone());
        draw_content(hdc, client.right, client.bottom, &title, &body);
        EndPaint(hwnd, &ps);
    }

    unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
        match msg {
            WM_PAINT => {
                paint(hwnd);
                0
            }
            WM_PRINTCLIENT => {
                // Cho phép PrintWindow/chụp màn hình lấy đúng nội dung: layered
                // window không tự vẽ lại qua DWM khi bị capture.
                let mut client: RECT = std::mem::zeroed();
                GetClientRect(hwnd, &mut client);
                let (title, body) = OSD_TEXT.with(|cell| cell.borrow().clone());
                draw_content(wparam as HDC, client.right, client.bottom, &title, &body);
                0
            }
            WM_ERASEBKGND => 1,
            WM_TIMER => {
                DestroyWindow(hwnd);
                0
            }
            WM_DESTROY => {
                PostQuitMessage(0);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wparam, lparam),
        }
    }

    /// Vẽ OSD ra PNG (nền trong suốt, góc bo) — dùng cho `--osd-dump` và kiểm thử
    /// trên máy không có desktop hiển thị (session 0 / CI).
    pub fn render_png(path: &std::path::Path, title: &str, body: &str) -> Result<(), String> {
        use windows_sys::Win32::Graphics::Gdi::{
            CreateCompatibleBitmap, CreateCompatibleDC, DeleteDC, GetDIBits, SelectObject, BITMAPINFO,
            BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS,
        };

        let scale = dpi_scale();
        let width = 380 * scale;
        let height = 104 * scale;
        let mut rgba = unsafe {
            let dc = CreateCompatibleDC(std::ptr::null_mut());
            if dc.is_null() {
                return Err("không tạo được DC".into());
            }
            // Phải tạo bitmap từ DC của màn hình: bitmap tạo từ memory DC rỗng
            // có thể là 1bpp và GDI sẽ vẽ/đọc ra rỗng.
            let screen = GetDC(std::ptr::null_mut());
            let bmp = CreateCompatibleBitmap(screen, width, height);
            ReleaseDC(std::ptr::null_mut(), screen);
            if bmp.is_null() {
                DeleteDC(dc);
                return Err("không tạo được bitmap".into());
            }
            let old = SelectObject(dc, bmp);
            draw_content(dc, width, height, title, body);

            let mut info: BITMAPINFO = std::mem::zeroed();
            info.bmiHeader = BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width,
                biHeight: -height, // top-down
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB,
                ..std::mem::zeroed()
            };
            let mut buf = vec![0u8; (width * height * 4) as usize];
            let lines =
                GetDIBits(dc, bmp, 0, height as u32, buf.as_mut_ptr().cast(), &mut info, DIB_RGB_COLORS);
            SelectObject(dc, old);
            DeleteObject(bmp);
            DeleteDC(dc);
            if lines == 0 {
                return Err("GetDIBits thất bại".into());
            }
            buf
        };

        // BGRA -> RGBA và cắt góc bo cho giống cửa sổ thật.
        let radius = 16.0 * scale as f32;
        let corner = |x: i32, y: i32| -> bool {
            let cx = if (x as f32) < radius {
                radius - x as f32
            } else if (x as f32) > (width as f32 - radius) {
                x as f32 - (width as f32 - radius)
            } else {
                0.0
            };
            let cy = if (y as f32) < radius {
                radius - y as f32
            } else if (y as f32) > (height as f32 - radius) {
                y as f32 - (height as f32 - radius)
            } else {
                0.0
            };
            cx * cx + cy * cy > radius * radius
        };
        for y in 0..height {
            for x in 0..width {
                let i = ((y * width + x) * 4) as usize;
                let (b, g, r) = (rgba[i], rgba[i + 1], rgba[i + 2]);
                let alpha = if corner(x, y) { 0 } else { 255 };
                rgba[i] = r;
                rgba[i + 1] = g;
                rgba[i + 2] = b;
                rgba[i + 3] = alpha;
            }
        }

        let file =
            std::fs::File::create(path).map_err(|err| format!("không tạo được {}: {err}", path.display()))?;
        let mut encoder = png::Encoder::new(std::io::BufWriter::new(file), width as u32, height as u32);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder.write_header().map_err(|err| format!("không ghi được PNG: {err}"))?;
        writer.write_image_data(&rgba).map_err(|err| format!("không ghi được PNG: {err}"))?;
        Ok(())
    }

    pub fn show_blocking(title: &str, body: &str) {
        OSD_TEXT.with(|cell| *cell.borrow_mut() = (title.to_owned(), body.to_owned()));
        let scale = dpi_scale();
        let width = 380 * scale;
        let height = 104 * scale;
        let (x, y) = center_on_active_monitor(width, height);
        unsafe {
            let instance = GetModuleHandleW(std::ptr::null());
            let class_name = wide("ViFastKeyOsd");
            let class = WNDCLASSW {
                style: CS_HREDRAW | CS_VREDRAW,
                lpfnWndProc: Some(wndproc),
                cbClsExtra: 0,
                cbWndExtra: 0,
                hInstance: instance,
                hIcon: std::ptr::null_mut(),
                hCursor: std::ptr::null_mut(),
                hbrBackground: std::ptr::null_mut(),
                lpszMenuName: std::ptr::null(),
                lpszClassName: class_name.as_ptr(),
            };
            // Từ lần hiện thứ hai lớp đã tồn tại: RegisterClassW trả 0, bỏ qua.
            RegisterClassW(&class);
            let hwnd = CreateWindowExW(
                WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT,
                class_name.as_ptr(),
                class_name.as_ptr(),
                WS_POPUP,
                x,
                y,
                width,
                height,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                instance,
                std::ptr::null_mut(),
            );
            if hwnd.is_null() {
                return;
            }
            let radius = 16 * scale;
            let region = CreateRoundRectRgn(0, 0, width + 1, height + 1, radius, radius);
            if !region.is_null() {
                SetWindowRgn(hwnd, region, 1);
            }
            SetLayeredWindowAttributes(hwnd, 0, 235, LWA_ALPHA);
            ShowWindow(hwnd, SW_SHOWNOACTIVATE);
            SetTimer(hwnd, 1, 1200, None);

            let mut msg: MSG = std::mem::zeroed();
            while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    }
}
