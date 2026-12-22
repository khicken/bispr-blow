// The pill's window: on top of everything, never focused, and in nobody's way. What it draws is in
// ui/pill.slint.

use std::cell::Cell;
use std::path::Path;
use std::rc::Rc;
use std::time::Duration;

use anyhow::{Context, Result};
use slint::winit_030::winit::{self, event::WindowEvent, platform::windows::WindowAttributesExtWindows};
use slint::winit_030::{EventResult, WinitWindowAccessor};
use slint::{ComponentHandle, Model, Timer, TimerMode, VecModel};
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateRectRgn, GetMonitorInfoW, MONITOR_DEFAULTTONEAREST, MONITORINFO, MonitorFromWindow, SetWindowRgn,
};
use windows::Win32::UI::Shell::{DefSubclassProc, SetWindowSubclass};
use windows::Win32::UI::WindowsAndMessaging::{
    GWL_EXSTYLE, GetForegroundWindow, GetWindowLongPtrW, HWND_TOPMOST, MA_NOACTIVATE, STYLESTRUCT, SWP_NOACTIVATE,
    SWP_NOSIZE, SetWindowLongPtrW, SetWindowPos, WM_MOUSEACTIVATE, WM_STYLECHANGING, WS_EX_APPWINDOW, WS_EX_NOACTIVATE,
    WS_EX_TOOLWINDOW,
};

slint::include_modules!();

const BARS: usize = 14;

pub struct RecordingPill {
    pub ui: Pill,
    levels: Rc<VecModel<f32>>,
    follow: Timer,
}

impl RecordingPill {
    // Call before any window exists.
    pub fn select_backend() -> Result<()> {
        slint::BackendSelector::new()
            .backend_name("winit".into())
            .renderer_name("skia".into())
            .with_winit_window_attributes_hook(|attributes| {
                // Off screen, so its first frame is never at the default position.
                attributes
                    .with_active(false)
                    .with_skip_taskbar(true)
                    .with_position(winit::dpi::PhysicalPosition::new(-32000, -32000))
            })
            .select()?;
        Ok(())
    }

    pub fn new() -> Result<Self> {
        let ui = Pill::new()?;
        // Windows 10 has only the older of the two.
        let fluent = std::env::var("windir").is_ok_and(|w| Path::new(&w).join(r"Fonts\SegoeIcons.ttf").exists());
        ui.set_icon_font(if fluent { "Segoe Fluent Icons" } else { "Segoe MDL2 Assets" }.into());
        let levels = Rc::new(VecModel::from(vec![0.0; BARS]));
        ui.set_levels(levels.clone().into());
        let weak = ui.as_weak();
        let settle = Timer::default();
        let room = Rc::new(Cell::new((ui.get_capsule_width(), ui.get_capsule_height())));
        ui.on_resizing(move |width, height| {
            let Some(ui) = weak.upgrade() else { return };
            // Room for every size it passes through, then only what it settles at.
            let (wide, tall) = room.get();
            room.set((wide.max(width), tall.max(height)));
            take_clicks_in(&ui, room.get());
            let (weak, room) = (weak.clone(), room.clone());
            settle.start(TimerMode::SingleShot, Duration::from_millis(ui.get_grow() as u64 + 20), move || {
                if let Some(ui) = weak.upgrade() {
                    room.set((width, height));
                    take_clicks_in(&ui, (width, height));
                }
            });
        });
        Ok(Self { ui, levels, follow: Timer::default() })
    }

    pub fn show(&self) -> Result<()> {
        self.ui.show()?;
        let weak = self.ui.as_weak();
        slint::spawn_local(async move {
            let Some(ui) = weak.upgrade() else { return };
            if ui.window().winit_window().await.is_err() {
                return;
            }
            if let Err(e) = never_focus(&ui) {
                eprintln!("pill {e:#}");
            }
            take_clicks_in(&ui, (ui.get_capsule_width(), ui.get_capsule_height()));
            place(&ui);
        })?;
        // A display with another scale resizes the window after it arrives there.
        let weak = self.ui.as_weak();
        self.ui.window().on_winit_window_event(move |_, event| {
            if matches!(event, WindowEvent::Resized(_) | WindowEvent::ScaleFactorChanged { .. }) {
                let weak = weak.clone();
                Timer::single_shot(Duration::ZERO, move || {
                    if let Some(ui) = weak.upgrade() {
                        take_clicks_in(&ui, (ui.get_capsule_width(), ui.get_capsule_height()));
                        place(&ui);
                    }
                });
            }
            EventResult::Propagate
        });
        // Follows the display the user is working on.
        let weak = self.ui.as_weak();
        self.follow.start(TimerMode::Repeated, Duration::from_secs(2), move || {
            if let Some(ui) = weak.upgrade() {
                place(&ui);
            }
        });
        Ok(())
    }

    // Fast attack, slow release, like a meter needle: speech is mostly gaps, and the floor turns a gap
    // into a tail instead of a dropout.
    pub fn level(&self, level: f32) {
        let previous = self.levels.row_data(BARS - 1).unwrap_or_default();
        for i in 1..BARS {
            self.levels.set_row_data(i - 1, self.levels.row_data(i).unwrap_or_default());
        }
        self.levels.set_row_data(BARS - 1, level.max(previous * 0.82));
    }
}

pub fn hwnd(ui: &Pill) -> Option<HWND> {
    use winit::raw_window_handle::{HasWindowHandle, RawWindowHandle};
    ui.window().with_winit_window(|window| match window.window_handle().ok()?.as_raw() {
        RawWindowHandle::Win32(handle) => Some(HWND(handle.hwnd.get() as _)),
        _ => None,
    })?
}

// Bottom centre of the display holding the foreground window, on the taskbar's top edge.
fn place(ui: &Pill) {
    let Some(hwnd) = hwnd(ui) else { return };
    let size = ui.window().size();
    unsafe {
        let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        if !GetMonitorInfoW(MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTONEAREST), &mut info).as_bool() {
            return;
        }
        let RECT { left, right, bottom, .. } = info.rcWork;
        let x = left + (right - left - size.width as i32) / 2;
        let _ = SetWindowPos(hwnd, Some(HWND_TOPMOST), x, bottom - size.height as i32, 0, 0, SWP_NOACTIVATE | SWP_NOSIZE);
    }
}

fn never_focus(ui: &Pill) -> Result<()> {
    let hwnd = hwnd(ui).context("no window")?;
    unsafe {
        SetWindowSubclass(hwnd, Some(keep_style), 1, 0).ok()?;
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE, GetWindowLongPtrW(hwnd, GWL_EXSTYLE));
    }
    Ok(())
}

// winit writes the whole style again whenever it changes one flag, so these are put back each time.
unsafe extern "system" fn keep_style(hwnd: HWND, message: u32, w: WPARAM, l: LPARAM, _: usize, _: usize) -> LRESULT {
    match message {
        WM_STYLECHANGING if w.0 as i32 == GWL_EXSTYLE.0 => {
            let style = unsafe { &mut *(l.0 as *mut STYLESTRUCT) };
            style.styleNew |= (WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW).0;
            style.styleNew &= !WS_EX_APPWINDOW.0;
            LRESULT(0)
        }
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        _ => unsafe { DefSubclassProc(hwnd, message, w, l) },
    }
}

// Windows gives a click to this window even where it is transparent, so the window is cut down to the
// capsule and its shadow, and the rest goes to whatever is underneath.
fn take_clicks_in(ui: &Pill, (width, height): (f32, f32)) {
    let Some(hwnd) = hwnd(ui) else { return };
    let (window, scale) = (ui.window().size(), ui.window().scale_factor());
    let margin = ui.get_margin();
    let half = ((width / 2.0 + margin) * scale).ceil() as i32;
    let tall = ((height + 2.0 * margin) * scale).ceil() as i32;
    let (middle, bottom) = (window.width as i32 / 2, window.height as i32);
    unsafe {
        // Windows owns the region from here.
        SetWindowRgn(hwnd, Some(CreateRectRgn(middle - half, bottom - tall, middle + half, bottom)), true);
    }
}
