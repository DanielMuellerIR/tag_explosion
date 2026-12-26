use tauri::WebviewWindow;

/// Logische Trefferzonen der angepassten Windows-11-DWM-Titelzeile.
/// Die reine Geometrie bleibt plattformneutral testbar (100 % & 150 % DPI).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HitRegion {
    Client,
    Top,
    TopLeft,
    TopRight,
    Left,
    Right,
    Bottom,
    BottomLeft,
    BottomRight,
    MinButton,
    MaxButton,
    CloseButton,
}

pub const CAPTION_BUTTON_WIDTH_DIP: i32 = 46;
pub const CAPTION_BUTTON_HEIGHT_DIP: i32 = 52;
pub const RESIZE_BORDER_DIP: i32 = 6;

fn scale_dip(dip: i32, dpi: u32) -> i32 {
    let dpi = dpi.max(96) as i32;
    (dip * dpi + 48) / 96
}

/// Berechnet die `WM_NCHITTEST`-Trefferzone unter Berücksichtigung des
/// tatsächlichen Client-Rechtecks innerhalb des äußeren Fensterrahmens.
///
/// `WM_NCCALCSIZE` zieht seitlich `frame_x` und unten `frame_y` (sowie im
/// maximierten Zustand oben `frame_y`) ab. Die rechtsbündigen CSS-Caption-Buttons
/// (`46×52 DIP`) orientieren sich exakt am Client-Rechteck; der äußere DWM-Rahmen
/// außerhalb des Client-Bereichs bleibt als Resize-Rand erhalten.
pub fn hit_test_window_with_frame(
    rel_x: i32,
    rel_y: i32,
    win_width: i32,
    win_height: i32,
    frame_x: i32,
    frame_y: i32,
    dpi: u32,
    maximized: bool,
) -> HitRegion {
    if rel_x < 0 || rel_y < 0 || rel_x >= win_width || rel_y >= win_height {
        return HitRegion::Client;
    }
    let inset_x = frame_x.max(0);
    let inset_y = frame_y.max(0);
    let client_left = inset_x;
    let client_right = (win_width - inset_x).max(client_left);
    let client_top = if maximized { inset_y } else { 0 };
    let client_bottom = (win_height - inset_y).max(client_top);
    let client_w = client_right - client_left;

    let border = scale_dip(RESIZE_BORDER_DIP, dpi);
    let btn_w = scale_dip(CAPTION_BUTTON_WIDTH_DIP, dpi);
    let btn_h = scale_dip(CAPTION_BUTTON_HEIGHT_DIP, dpi);

    // 1. Caption-Buttons exakt an den CSS-Rechtskanten des Client-Rechtecks prüfen.
    //    Im nicht-maximierten Zustand bleibt oben ein schmaler Resize-Streifen erhalten.
    let top_resize = if maximized { 0 } else { (border / 2).max(2) };
    let cy = rel_y - client_top;
    let cx = rel_x - client_left;
    if cx >= 0 && cx < client_w && cy >= top_resize && cy < btn_h {
        if cx >= client_w - btn_w {
            return HitRegion::CloseButton;
        }
        if cx >= client_w - 2 * btn_w {
            return HitRegion::MaxButton;
        }
        if cx >= client_w - 3 * btn_w {
            return HitRegion::MinButton;
        }
    }

    if !maximized {
        let on_left = rel_x < (client_left + border).min(win_width);
        let on_right = rel_x >= (client_right - border).max(0);
        let on_top = rel_y < border;
        let on_bottom = rel_y >= (client_bottom - border).max(0);
        match (on_left, on_right, on_top, on_bottom) {
            (true, _, true, _) => return HitRegion::TopLeft,
            (_, true, true, _) => return HitRegion::TopRight,
            (true, _, _, true) => return HitRegion::BottomLeft,
            (_, true, _, true) => return HitRegion::BottomRight,
            (_, _, true, _) => return HitRegion::Top,
            (_, _, _, true) => return HitRegion::Bottom,
            (true, _, _, _) => return HitRegion::Left,
            (_, true, _, _) => return HitRegion::Right,
            _ => {}
        }
    }

    HitRegion::Client
}

/// Kompatibilitätshelfer für rahmenlose Geometrie (`frame_x = 0, frame_y = 0`).
#[cfg(test)]
pub fn hit_test_region(
    rel_x: i32,
    rel_y: i32,
    width: i32,
    height: i32,
    dpi: u32,
    maximized: bool,
) -> HitRegion {
    hit_test_window_with_frame(rel_x, rel_y, width, height, 0, 0, dpi, maximized)
}

#[cfg(windows)]
mod win32 {
    use super::{hit_test_window_with_frame, HitRegion};
    use tauri::WebviewWindow;
    use windows_sys::Win32::{
        Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM},
        Graphics::Dwm::{
            DwmExtendFrameIntoClientArea, DwmSetWindowAttribute, DWMWA_USE_IMMERSIVE_DARK_MODE,
            DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_ROUND,
        },
        UI::{
            Controls::MARGINS,
            HiDpi::{GetDpiForWindow, GetSystemMetricsForDpi},
            Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass},
            WindowsAndMessaging::{
                GetWindowRect, IsZoomed, SetWindowPos, HTBOTTOM, HTBOTTOMLEFT, HTBOTTOMRIGHT,
                HTCLIENT, HTCLOSE, HTLEFT, HTMAXBUTTON, HTMINBUTTON, HTRIGHT, HTTOP, HTTOPLEFT,
                HTTOPRIGHT, NCCALCSIZE_PARAMS, SM_CXPADDEDBORDER, SM_CXSIZEFRAME, SM_CYSIZEFRAME,
                SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER,
                WM_NCCALCSIZE, WM_NCDESTROY, WM_NCHITTEST,
            },
        },
    };

    const DWM_SUBCLASS_ID: usize = 0x5458_4457; // "TXDW"

    fn window_hwnd(window: &WebviewWindow) -> Option<HWND> {
        window.hwnd().ok().map(|raw| raw.0 as HWND)
    }

    pub fn set_dark_mode(window: &WebviewWindow, dark: bool) {
        let Some(hwnd) = window_hwnd(window) else {
            return;
        };
        let value: i32 = if dark { 1 } else { 0 };
        unsafe {
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_USE_IMMERSIVE_DARK_MODE as u32,
                &value as *const i32 as *const _,
                std::mem::size_of::<i32>() as u32,
            );
        }
    }

    pub fn apply_chrome(window: &WebviewWindow, dark: bool) {
        let Some(hwnd) = window_hwnd(window) else {
            return;
        };
        unsafe {
            let margins = MARGINS {
                cxLeftWidth: 0,
                cxRightWidth: 0,
                cyTopHeight: 1,
                cyBottomHeight: 0,
            };
            let _ = DwmExtendFrameIntoClientArea(hwnd, &margins);

            let corner_pref = DWMWCP_ROUND as u32;
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_WINDOW_CORNER_PREFERENCE as u32,
                &corner_pref as *const u32 as *const _,
                std::mem::size_of::<u32>() as u32,
            );

            set_dark_mode(window, dark);
            let _ = SetWindowSubclass(hwnd, Some(dwm_subclass_proc), DWM_SUBCLASS_ID, 0);
            let _ = SetWindowPos(
                hwnd,
                std::ptr::null_mut(),
                0,
                0,
                0,
                0,
                SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
            );
        }
    }

    unsafe extern "system" fn dwm_subclass_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
        uid_subclass: usize,
        _dw_ref_data: usize,
    ) -> LRESULT {
        match msg {
            WM_NCCALCSIZE if wparam != 0 => {
                let params = &mut *(lparam as *mut NCCALCSIZE_PARAMS);
                let dpi = GetDpiForWindow(hwnd).max(96);
                let pad = GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                let frame_x = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + pad;
                let frame_y = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + pad;
                let rect = &mut params.rgrc[0];
                rect.left += frame_x;
                rect.right -= frame_x;
                rect.bottom -= frame_y;
                if IsZoomed(hwnd) != 0 {
                    rect.top += frame_y;
                }
                0
            }
            WM_NCHITTEST => {
                let mut rect = RECT {
                    left: 0,
                    top: 0,
                    right: 0,
                    bottom: 0,
                };
                if GetWindowRect(hwnd, &mut rect) != 0 {
                    let x = (lparam as u32 & 0xFFFF) as i16 as i32;
                    let y = ((lparam as u32 >> 16) & 0xFFFF) as i16 as i32;
                    let dpi = GetDpiForWindow(hwnd).max(96);
                    let pad = GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                    let frame_x = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + pad;
                    let frame_y = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + pad;
                    let region = hit_test_window_with_frame(
                        x - rect.left,
                        y - rect.top,
                        rect.right - rect.left,
                        rect.bottom - rect.top,
                        frame_x,
                        frame_y,
                        dpi,
                        IsZoomed(hwnd) != 0,
                    );
                    let mapped = match region {
                        HitRegion::CloseButton => Some(HTCLOSE),
                        HitRegion::MaxButton => Some(HTMAXBUTTON),
                        HitRegion::MinButton => Some(HTMINBUTTON),
                        HitRegion::TopLeft => Some(HTTOPLEFT),
                        HitRegion::TopRight => Some(HTTOPRIGHT),
                        HitRegion::BottomLeft => Some(HTBOTTOMLEFT),
                        HitRegion::BottomRight => Some(HTBOTTOMRIGHT),
                        HitRegion::Top => Some(HTTOP),
                        HitRegion::Bottom => Some(HTBOTTOM),
                        HitRegion::Left => Some(HTLEFT),
                        HitRegion::Right => Some(HTRIGHT),
                        HitRegion::Client => None,
                    };
                    if let Some(hit) = mapped {
                        return hit as LRESULT;
                    }
                }
                let fallback = DefSubclassProc(hwnd, msg, wparam, lparam);
                if fallback == HTCLIENT as LRESULT {
                    return fallback;
                }
                fallback
            }
            WM_NCDESTROY => {
                let _ = RemoveWindowSubclass(hwnd, Some(dwm_subclass_proc), uid_subclass);
                DefSubclassProc(hwnd, msg, wparam, lparam)
            }
            _ => DefSubclassProc(hwnd, msg, wparam, lparam),
        }
    }
}

#[cfg(windows)]
pub fn apply_chrome(window: &WebviewWindow, dark: bool) {
    win32::apply_chrome(window, dark);
}

#[cfg(windows)]
pub fn set_dark_mode(window: &WebviewWindow, dark: bool) {
    win32::set_dark_mode(window, dark);
}

#[cfg(not(windows))]
pub fn apply_chrome(_window: &WebviewWindow, _dark: bool) {}

#[cfg(not(windows))]
pub fn set_dark_mode(_window: &WebviewWindow, _dark: bool) {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn caption_buttons_take_precedence_over_right_resize_at_100_and_150_dpi() {
        for (dpi, width, height) in [(96u32, 1100, 760), (144u32, 1650, 1140)] {
            let btn_w = scale_dip(CAPTION_BUTTON_WIDTH_DIP, dpi);
            let btn_y = scale_dip(16, dpi);
            // Äußerste rechte Kante im Schließen-Button darf NICHT `Right` liefern.
            assert_eq!(
                hit_test_region(width - 1, btn_y, width, height, dpi, false),
                HitRegion::CloseButton
            );
            assert_eq!(
                hit_test_region(width - btn_w - 4, btn_y, width, height, dpi, false),
                HitRegion::MaxButton
            );
            assert_eq!(
                hit_test_region(width - 2 * btn_w - 4, btn_y, width, height, dpi, false),
                HitRegion::MinButton
            );
            // Unterhalb der Caption-Buttons bleibt der rechte Resize-Rand aktiv.
            assert_eq!(
                hit_test_region(width - 2, height / 2, width, height, dpi, false),
                HitRegion::Right
            );
            // Oberer Rand Mitte bleibt Resize.
            assert_eq!(
                hit_test_region(width / 2, 1, width, height, dpi, false),
                HitRegion::Top
            );
            // Client-Bereich Mitte bleibt Client.
            assert_eq!(
                hit_test_region(width / 2, height / 2, width, height, dpi, false),
                HitRegion::Client
            );
        }
    }

    #[test]
    fn maximized_window_disables_resize_borders_but_keeps_caption_buttons() {
        assert_eq!(
            hit_test_region(1099, 0, 1100, 760, 96, true),
            HitRegion::CloseButton
        );
        assert_eq!(
            hit_test_region(550, 0, 1100, 760, 96, true),
            HitRegion::Client
        );
        assert_eq!(
            hit_test_region(1099, 400, 1100, 760, 96, true),
            HitRegion::Client
        );
    }

    #[test]
    fn caption_buttons_align_with_client_rect_inside_dwm_frame_at_100_and_150_dpi() {
        for (dpi, client_w, client_h, frame_x, frame_y) in
            [(96u32, 1100, 760, 8, 8), (144u32, 1650, 1140, 12, 12)]
        {
            let win_w = client_w + 2 * frame_x;
            let win_h = client_h + frame_y;
            let btn_w = scale_dip(CAPTION_BUTTON_WIDTH_DIP, dpi);
            let btn_y = scale_dip(20, dpi);
            let client_right = frame_x + client_w;

            // Direkt am rechten Client-Rand → CloseButton; 1 px weiter rechts (im DWM-Rahmen) → Right.
            assert_eq!(
                hit_test_window_with_frame(
                    client_right - 1,
                    btn_y,
                    win_w,
                    win_h,
                    frame_x,
                    frame_y,
                    dpi,
                    false
                ),
                HitRegion::CloseButton
            );
            assert_eq!(
                hit_test_window_with_frame(
                    client_right,
                    btn_y,
                    win_w,
                    win_h,
                    frame_x,
                    frame_y,
                    dpi,
                    false
                ),
                HitRegion::Right
            );
            // Exakter Übergang Close <-> Max <-> Min <-> Client relativ zum Client-Rechteck.
            assert_eq!(
                hit_test_window_with_frame(
                    client_right - btn_w,
                    btn_y,
                    win_w,
                    win_h,
                    frame_x,
                    frame_y,
                    dpi,
                    false
                ),
                HitRegion::CloseButton
            );
            assert_eq!(
                hit_test_window_with_frame(
                    client_right - btn_w - 1,
                    btn_y,
                    win_w,
                    win_h,
                    frame_x,
                    frame_y,
                    dpi,
                    false
                ),
                HitRegion::MaxButton
            );
            assert_eq!(
                hit_test_window_with_frame(
                    client_right - 2 * btn_w - 1,
                    btn_y,
                    win_w,
                    win_h,
                    frame_x,
                    frame_y,
                    dpi,
                    false
                ),
                HitRegion::MinButton
            );
            assert_eq!(
                hit_test_window_with_frame(
                    client_right - 3 * btn_w - 1,
                    btn_y,
                    win_w,
                    win_h,
                    frame_x,
                    frame_y,
                    dpi,
                    false
                ),
                HitRegion::Client
            );
        }
    }
}
