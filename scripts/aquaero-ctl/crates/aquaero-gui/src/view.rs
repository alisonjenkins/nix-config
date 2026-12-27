//! Draws the window from the [`Model`] and turns clicks and drags into its
//! steps. Each frame first collects what was asked, then runs it, so no
//! widget holds the session while it changes.

use aquaero::editor::draft::{mode_name, Draft};
use aquaero::editor::session::{sharing_text, Screen, Session, Status, UNLISTED_BYTES};
use aquaero::live_feed::{self, LiveFeed, LiveState};
use aquaero::plan::Plan;
use aquaero::show::ShownCurve;
use std::time::{Duration, Instant};

use eframe::egui;
use egui::{Color32, RichText};
use egui_plot::{HLine, Line, Plot, PlotBounds, PlotPoint, PlotTransform, Points, Text, VLine};

use crate::model::Model;

/// How near, in screen points, a press must be to a curve point to pick it up.
const GRAB_RADIUS: f32 = 16.0;

const ERROR: Color32 = Color32::from_rgb(0xe0, 0x50, 0x50);
const STALE: Color32 = Color32::from_rgb(0xe0, 0xb0, 0x40);
/// The current temperature and controller output on a curve.
const NOW: Color32 = Color32::from_rgb(0x40, 0xc0, 0xe0);

/// Redraw this often while a device is open, so an old reading is marked
/// stale even when the reader has nothing new.
const LIVE_REDRAW: Duration = Duration::from_secs(1);

/// Where the live readings of the device with this serial (or the only one,
/// for `None`) come from. Read on a thread of their own, never the UI's.
pub type LiveSource = Box<dyn FnMut(Option<&str>) -> live_feed::Opener>;

enum Step {
    Open(String),
    Close,
    Select(usize),
    Edit,
    Review,
    Confirm,
    Back,
    Reload,
    SetPoint(usize, f64, f64),
    SetMin(f64),
    NextController,
    ToggleMode,
}

pub struct GuiApp {
    model: Model,
    /// The curve point being dragged on the plot.
    dragging: Option<usize>,
    live_source: Option<LiveSource>,
    /// The serial last picked, for the live reader to open.
    live_serial: Option<String>,
    live: Option<LiveFeed>,
}

impl GuiApp {
    pub fn new(model: Model) -> Self {
        Self {
            model,
            dragging: None,
            live_source: None,
            live_serial: None,
            live: None,
        }
    }

    /// Shows live readings from `source` while a device is open.
    pub fn with_live(mut self, source: LiveSource) -> Self {
        self.live_source = Some(source);
        self
    }

    /// The latest live readings, when a reader is running.
    pub fn live_state(&self) -> Option<LiveState> {
        self.live.as_ref().map(LiveFeed::state)
    }

    /// Starts the live reader once a device is open; stops it once none is.
    fn keep_live(&mut self, ctx: &egui::Context) {
        if self.model.session().is_none() {
            self.live = None;
            return;
        }
        if self.live.is_none() {
            if let Some(source) = self.live_source.as_mut() {
                let opener = source(self.live_serial.as_deref());
                let ctx = ctx.clone();
                self.live = Some(LiveFeed::spawn(opener, move || ctx.request_repaint()));
            }
        }
        if self.live.is_some() {
            ctx.request_repaint_after(LIVE_REDRAW);
        }
    }

    pub fn model(&self) -> &Model {
        &self.model
    }

    /// Draws one frame into `ui` and runs what it asked for.
    pub fn show(&mut self, ui: &mut egui::Ui) {
        if self.model.frame() {
            ui.ctx().request_repaint();
        }
        self.keep_live(ui.ctx());
        let mut steps = Vec::new();
        self.draw(ui, &mut steps);
        for step in steps {
            self.run(step);
        }
    }

    fn run(&mut self, step: Step) {
        match step {
            Step::Open(serial) => {
                self.model.open(Some(&serial));
                self.live_serial = Some(serial);
                self.live = None;
            }
            Step::Close => self.model.close(),
            Step::Select(index) => self.model.act(|session, _| session.select(index)),
            Step::Edit => self.model.act(|session, _| session.edit()),
            Step::Review => self.model.act(|session, backend| session.review(backend)),
            Step::Confirm => self.model.act(|session, _| session.confirm()),
            Step::Back => self.model.act(|session, _| session.back()),
            Step::Reload => self.model.act(|session, backend| session.reload(backend)),
            Step::SetPoint(index, temp, percent) => self.model.act(|session, _| {
                if let Some(draft) = session.draft_mut() {
                    draft.set_point(index, temp, percent);
                }
            }),
            Step::SetMin(percent) => self.model.act(|session, _| {
                if let Some(draft) = session.draft_mut() {
                    draft.set_min(percent);
                }
            }),
            Step::NextController => self.model.act(|session, _| session.next_controller()),
            Step::ToggleMode => self.model.act(|session, _| session.toggle_mode()),
        }
    }

    fn draw(&mut self, ui: &mut egui::Ui, steps: &mut Vec<Step>) {
        let choice = !self.model.devices().is_empty();
        egui::Panel::top("header").show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.heading("aquaero");
                if let Some(session) = self.model.session() {
                    ui.label(session.label());
                    if choice
                        && ui
                            .add_enabled(!session.busy(), egui::Button::new("Other device"))
                            .clicked()
                    {
                        steps.push(Step::Close);
                    }
                }
            });
        });
        egui::Panel::bottom("status").show(ui, |ui| {
            let status = self.model.session().and_then(Session::status);
            match status {
                Some(Status::Info(text)) => {
                    ui.label(text.as_str());
                }
                Some(Status::Error(text)) => {
                    ui.colored_label(ERROR, text.as_str());
                }
                None => {
                    ui.label(" ");
                }
            }
        });
        let live = self.live_state();
        egui::CentralPanel::default().show(ui, |ui| {
            let Some(session) = self.model.session() else {
                draw_picker(ui, self.model.devices(), self.model.error(), steps);
                return;
            };
            egui::ScrollArea::vertical().show(ui, |ui| match session.screen() {
                Screen::Overview => draw_overview(ui, session, live.as_ref(), steps),
                Screen::Edit => draw_editor(ui, session, &mut self.dragging, steps),
                Screen::Review(plan) => draw_review(ui, plan, steps),
                Screen::Writing(plan) => {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label(
                            "writing to the device: backing up, writing, saving, reading back",
                        );
                    });
                    draw_changes(ui, plan);
                }
            });
        });
    }
}

impl eframe::App for GuiApp {
    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        self.show(ui);
    }
}

fn draw_picker(ui: &mut egui::Ui, devices: &[String], error: Option<&str>, steps: &mut Vec<Step>) {
    if let Some(error) = error {
        ui.colored_label(ERROR, error);
    }
    if devices.is_empty() {
        return;
    }
    ui.heading("Choose an aquaero");
    for serial in devices {
        if ui.button(serial).clicked() {
            steps.push(Step::Open(serial.clone()));
        }
    }
}

fn draw_overview(
    ui: &mut egui::Ui,
    session: &Session,
    live: Option<&LiveState>,
    steps: &mut Vec<Step>,
) {
    let shown = session.shown();
    ui.label(format!(
        "data version {}, firmware {}",
        shown.data_version, shown.verified_firmware
    ));
    ui.heading("Fans");
    egui::Grid::new("fans").striped(true).show(ui, |ui| {
        for title in [
            "fan",
            "minimum",
            "maximum",
            "controller",
            "mode",
            "hold minimum",
        ] {
            ui.strong(title);
        }
        ui.end_row();
        for (index, fan) in shown.fans.iter().enumerate() {
            if ui
                .selectable_label(index == session.selected(), format!("fan {}", fan.fan))
                .clicked()
            {
                steps.push(Step::Select(index));
            }
            ui.label(percent(i64::from(fan.min_hundredths)));
            ui.label(percent(i64::from(fan.max_hundredths)));
            ui.label(fan.controller.as_str());
            ui.label(fan.mode.as_str());
            ui.label(if fan.hold_min_power { "yes" } else { "no" });
            ui.end_row();
        }
    });
    ui.separator();
    if let Some(fan) = session.selected_fan() {
        match session.curve_for(fan.fan) {
            Some(curve) => draw_device_curve(ui, curve, live),
            None => {
                ui.label(format!(
                    "fan {} is not driven by a curve controller",
                    fan.fan
                ));
            }
        }
        match session.draft() {
            Ok(_) => {
                if ui
                    .button(format!("Edit the fan {} curve", fan.fan))
                    .clicked()
                {
                    steps.push(Step::Edit);
                }
            }
            Err(why) => {
                ui.label(format!("fan {}'s curve cannot be edited: {why}", fan.fan));
            }
        }
    }
    ui.separator();
    ui.heading("Live readings");
    draw_live(ui, live);
    ui.separator();
    if ui.button("Read the device again").clicked() {
        steps.push(Step::Reload);
    }
}

fn draw_live(ui: &mut egui::Ui, live: Option<&LiveState>) {
    let Some(state) = live else {
        ui.label("live readings are not being read");
        return;
    };
    let now = Instant::now();
    let [head, sensors, fans] = state.summary(now);
    if state.is_stale(now) {
        ui.colored_label(STALE, head);
    } else {
        ui.label(head);
    }
    if !sensors.is_empty() {
        ui.label(sensors);
    }
    if !fans.is_empty() {
        ui.label(fans);
    }
}

fn draw_device_curve(ui: &mut egui::Ui, curve: &ShownCurve, live: Option<&LiveState>) {
    ui.label(format!(
        "curve controller {}, from {}",
        curve.slot, curve.data_source
    ));
    let now = live
        .and_then(|state| state.fresh_readings(Instant::now()))
        .and_then(|readings| curve.live_point(readings));
    if let Some(now) = &now {
        ui.label(now.caption());
    }
    let points: Vec<[f64; 2]> = curve
        .points
        .iter()
        .map(|(temp, output)| [units(i64::from(*temp)), units(i64::from(*output))])
        .collect();
    fixed_plot("device-curve", "temperature (°C)", "controller output (%)").show(ui, |plot| {
        plot.set_plot_bounds(PlotBounds::from_min_max([0.0, 0.0], [100.0, 100.0]));
        plot.line(Line::new("curve", points.clone()));
        plot.points(Points::new("points", points).radius(4.0));
        if let Some(now) = &now {
            let at = [
                units(i64::from(now.temp_hundredths)),
                units(i64::from(now.output_hundredths)),
            ];
            plot.vline(VLine::new("now", at[0]).color(NOW));
            plot.points(
                Points::new("now point", vec![at])
                    .radius(7.0)
                    .filled(true)
                    .color(NOW),
            );
            plot.text(
                Text::new("now label", PlotPoint::new(at[0], at[1]), now.caption())
                    .anchor(egui::Align2::LEFT_BOTTOM)
                    .color(NOW),
            );
        }
    });
}

fn draw_editor(
    ui: &mut egui::Ui,
    session: &Session,
    dragging: &mut Option<usize>,
    steps: &mut Vec<Step>,
) {
    let draft = match session.draft() {
        Ok(draft) => draft,
        Err(why) => {
            ui.colored_label(ERROR, format!("no curve to edit: {why}"));
            if ui.button("Back").clicked() {
                steps.push(Step::Back);
            }
            return;
        }
    };
    ui.heading(format!("Fan {} curve", draft.fan));
    ui.horizontal(|ui| {
        let slot = draft
            .controller
            .map_or_else(|| "next free".to_owned(), |slot| slot.to_string());
        ui.label(format!("curve controller {slot}"));
        if ui.button("Next controller").clicked() {
            steps.push(Step::NextController);
        }
        ui.label(format!("mode: {}", mode_name(draft.mode)));
        if ui
            .add_enabled(
                session.can_pwm(draft.fan),
                egui::Button::new("Switch PWM / power"),
            )
            .clicked()
        {
            steps.push(Step::ToggleMode);
        }
    });
    ui.label("drag a point, or type a value below");
    draw_draft_plot(ui, draft, dragging, steps);
    draw_draft_values(ui, draft, steps);
    if let Some(sharing) = session.draft_sharing() {
        ui.colored_label(STALE, sharing);
    }
    let problem = session.draft_problem();
    if let Some(problem) = &problem {
        ui.colored_label(ERROR, problem.as_str());
    }
    ui.horizontal(|ui| {
        if ui
            .add_enabled(problem.is_none(), egui::Button::new("Review the change"))
            .clicked()
        {
            steps.push(Step::Review);
        }
        if ui.button("Back").clicked() {
            steps.push(Step::Back);
        }
    });
}

fn draw_draft_plot(
    ui: &mut egui::Ui,
    draft: &Draft,
    dragging: &mut Option<usize>,
    steps: &mut Vec<Step>,
) {
    let points: Vec<[f64; 2]> = draft
        .points
        .iter()
        .map(|(temp, percent)| [units(*temp), units(*percent)])
        .collect();
    let min = units(draft.min);
    let shown = fixed_plot("draft-curve", "temperature (°C)", "fan power (%)").show(ui, |plot| {
        plot.set_plot_bounds(PlotBounds::from_min_max([0.0, 0.0], [100.0, 100.0]));
        plot.hline(HLine::new("minimum", min));
        plot.line(Line::new("curve", points.clone()));
        plot.points(
            Points::new("points", points.clone())
                .radius(6.0)
                .filled(true),
        );
    });
    let response = shown.response;
    let pointer = response.interact_pointer_pos();
    if response.drag_started() {
        *dragging = pointer.and_then(|pos| nearest(&shown.transform, &points, pos));
    }
    if let (Some(index), Some(pos)) = (*dragging, pointer) {
        if response.dragged() {
            let value = shown.transform.value_from_position(pos);
            steps.push(Step::SetPoint(index, value.x, value.y));
        }
    }
    if response.drag_stopped() {
        *dragging = None;
    }
}

/// The point drawn within [`GRAB_RADIUS`] of `pos`, nearest first.
fn nearest(transform: &PlotTransform, points: &[[f64; 2]], pos: egui::Pos2) -> Option<usize> {
    points
        .iter()
        .enumerate()
        .map(|(index, [x, y])| {
            let at = transform.position_from_point(&PlotPoint::new(*x, *y));
            (index, at.distance(pos))
        })
        .filter(|(_, distance)| *distance <= GRAB_RADIUS)
        .min_by(|a, b| a.1.total_cmp(&b.1))
        .map(|(index, _)| index)
}

fn draw_draft_values(ui: &mut egui::Ui, draft: &Draft, steps: &mut Vec<Step>) {
    egui::Grid::new("draft-values").show(ui, |ui| {
        ui.strong("");
        ui.strong("temperature (°C)");
        ui.strong("fan power (%)");
        ui.end_row();
        ui.label("minimum power");
        ui.label("");
        let mut min = units(draft.min);
        if ui
            .add(percent_drag(&mut min))
            .accessible_name("minimum fan power")
            .changed()
        {
            steps.push(Step::SetMin(min));
        }
        ui.end_row();
        for (index, (temp, power)) in draft.points.iter().enumerate() {
            let (mut temp, mut power) = (units(*temp), units(*power));
            let name = format!("point {}", index.saturating_add(1));
            ui.label(name.as_str());
            let temp_changed = ui
                .add(
                    egui::DragValue::new(&mut temp)
                        .range(0.0..=100.0)
                        .speed(0.5)
                        .fixed_decimals(1),
                )
                .accessible_name(format!("{name} temperature"))
                .changed();
            let power_changed = ui
                .add(percent_drag(&mut power))
                .accessible_name(format!("{name} fan power"))
                .changed();
            if temp_changed || power_changed {
                steps.push(Step::SetPoint(index, temp, power));
            }
            ui.end_row();
        }
    });
}

fn percent_drag(value: &mut f64) -> egui::DragValue<'_> {
    egui::DragValue::new(value)
        .range(0.0..=100.0)
        .speed(1.0)
        .fixed_decimals(0)
}

fn draw_review(ui: &mut egui::Ui, plan: &Plan, steps: &mut Vec<Step>) {
    ui.heading("This will be written to the device");
    draw_changes(ui, plan);
    ui.separator();
    if let Some(sharing) = sharing_text(&plan.shared) {
        ui.colored_label(STALE, sharing);
    }
    if !plan.untouched_equal {
        ui.colored_label(ERROR, UNLISTED_BYTES);
    }
    ui.label("a backup of the current configuration is saved first");
    ui.horizontal(|ui| {
        if ui
            .add_enabled(
                plan.untouched_equal,
                egui::Button::new("Write these changes"),
            )
            .clicked()
        {
            steps.push(Step::Confirm);
        }
        if ui.button("Back").clicked() {
            steps.push(Step::Back);
        }
    });
}

fn draw_changes(ui: &mut egui::Ui, plan: &Plan) {
    for change in &plan.changes {
        ui.strong(change.name.as_str());
        ui.label(
            RichText::new(format!("- {}", change.old))
                .monospace()
                .color(ERROR),
        );
        ui.label(
            RichText::new(format!("+ {}", change.new))
                .monospace()
                .color(Color32::from_rgb(0x50, 0xb0, 0x50)),
        );
    }
}

/// A plot fixed to 0 to 100 on both axes, which the pointer cannot pan or zoom.
fn fixed_plot<'a>(id: &'a str, x: &'a str, y: &'a str) -> Plot<'a> {
    Plot::new(id)
        .height(280.0)
        .allow_drag(false)
        .allow_zoom(false)
        .allow_scroll(false)
        .allow_boxed_zoom(false)
        .allow_double_click_reset(false)
        .x_axis_label(x)
        .y_axis_label(y)
}

fn units(hundredths: i64) -> f64 {
    hundredths as f64 / 100.0
}

fn percent(hundredths: i64) -> String {
    format!("{} %", units(hundredths))
}
