//! Drawing the state. Nothing here changes it.

use std::time::Instant;

use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Borders, Cell, Paragraph, Row as TableRow, Table, Wrap};
use ratatui::Frame;

use aquaero::editor::session::sharing_text;
use aquaero::live_feed::LiveState;
use aquaero::plan::Plan;

use crate::app::{App, Screen, Status};
use crate::keys;
use crate::picker::Picker;
use aquaero::editor::draft::{mode_name, Column, Draft, Row};

pub fn draw(frame: &mut Frame, app: &App, live_state: &LiveState) {
    let [header, body, live, status, help] = Layout::vertical([
        Constraint::Length(1),
        Constraint::Min(8),
        Constraint::Length(5),
        Constraint::Length(1),
        Constraint::Length(1),
    ])
    .areas(frame.area());

    frame.render_widget(
        Paragraph::new(format!(
            "aquaero {}   configuration version {}",
            app.label(),
            app.shown().data_version
        ))
        .style(Style::new().add_modifier(Modifier::BOLD)),
        header,
    );

    let [fans, detail] =
        Layout::horizontal([Constraint::Percentage(55), Constraint::Percentage(45)]).areas(body);
    draw_fans(frame, app, fans);
    match app.screen() {
        Screen::Overview => draw_curve(frame, app, live_state, detail),
        Screen::Edit => draw_editor(frame, app, detail),
        Screen::Review(plan) | Screen::Writing(plan) => draw_plan(frame, plan, detail),
    }

    draw_live(frame, live_state, live);
    draw_status(frame, app.status(), status);
    let help_text = match app.screen() {
        Screen::Overview => keys::OVERVIEW_HELP,
        Screen::Edit => keys::EDIT_HELP,
        Screen::Review(_) => keys::REVIEW_HELP,
        Screen::Writing(_) => "writing, please wait",
    };
    frame.render_widget(
        Paragraph::new(help_text).style(Style::new().fg(Color::DarkGray)),
        help,
    );
}

pub fn draw_picker(frame: &mut Frame, picker: &Picker) {
    let [list, help] =
        Layout::vertical([Constraint::Min(3), Constraint::Length(1)]).areas(frame.area());
    let rows = picker.labels().iter().enumerate().map(|(index, label)| {
        let style = if index == picker.selected() {
            Style::new().add_modifier(Modifier::REVERSED)
        } else {
            Style::new()
        };
        Line::styled(label.clone(), style)
    });
    frame.render_widget(
        Paragraph::new(rows.collect::<Vec<_>>()).block(
            Block::new()
                .borders(Borders::ALL)
                .title(" more than one aquaero is connected: pick one "),
        ),
        list,
    );
    frame.render_widget(Paragraph::new(keys::PICKER_HELP), help);
}

fn draw_fans(frame: &mut Frame, app: &App, area: Rect) {
    let header = TableRow::new(["fan", "mode", "min", "max", "hold min", "controller"])
        .style(Style::new().add_modifier(Modifier::BOLD));
    let rows = app.shown().fans.iter().enumerate().map(|(index, fan)| {
        let style = if index == app.selected() {
            Style::new().add_modifier(Modifier::REVERSED)
        } else {
            Style::new()
        };
        TableRow::new(vec![
            Cell::from(fan.fan.to_string()),
            Cell::from(fan.mode.clone()),
            Cell::from(percent(i64::from(fan.min_hundredths))),
            Cell::from(percent(i64::from(fan.max_hundredths))),
            Cell::from(if fan.hold_min_power { "on" } else { "off" }),
            Cell::from(fan.controller.clone()),
        ])
        .style(style)
    });
    let widths = [
        Constraint::Length(3),
        Constraint::Length(17),
        Constraint::Length(8),
        Constraint::Length(8),
        Constraint::Length(8),
        Constraint::Min(10),
    ];
    frame.render_widget(
        Table::new(rows, widths)
            .header(header)
            .block(Block::new().borders(Borders::ALL).title(" fans ")),
        area,
    );
}

fn draw_curve(frame: &mut Frame, app: &App, live_state: &LiveState, area: Rect) {
    let block = Block::new().borders(Borders::ALL).title(" curve ");
    let Some(fan) = app.selected_fan() else {
        frame.render_widget(Paragraph::new("no fans").block(block), area);
        return;
    };
    let Some(curve) = app.curve_for(fan.fan) else {
        frame.render_widget(
            Paragraph::new(format!(
                "fan {} is not driven by a curve controller",
                fan.fan
            ))
            .block(block),
            area,
        );
        return;
    };
    let mut lines = vec![Line::from(format!(
        "curve controller {}, from {}",
        curve.slot, curve.data_source
    ))];
    let now = live_state
        .fresh_readings(Instant::now())
        .and_then(|readings| curve.live_point(readings));
    if let Some(now) = now {
        lines.push(Line::styled(now.caption(), Style::new().fg(Color::Cyan)));
    }
    lines.push(Line::from("temperature    controller output"));
    lines.extend(curve.points.iter().map(|(temp, output)| {
        Line::from(format!(
            "{:>9}    {:>9}",
            celsius(i64::from(*temp)),
            percent(i64::from(*output))
        ))
    }));
    frame.render_widget(Paragraph::new(lines).block(block), area);
}

fn draw_editor(frame: &mut Frame, app: &App, area: Rect) {
    let Ok(draft) = app.draft() else {
        let block = Block::new().borders(Borders::ALL).title(" edit ");
        frame.render_widget(Paragraph::new("no curve to edit").block(block), area);
        return;
    };
    let block = Block::new()
        .borders(Borders::ALL)
        .title(format!(" edit fan {} ", draft.fan));
    let (cursor_row, column) = app.cursor();
    let mut lines = vec![Line::from(format!(
        "curve controller {}   mode {}",
        draft
            .controller
            .map_or_else(|| "next free".to_owned(), |slot| slot.to_string()),
        mode_name(draft.mode)
    ))];
    lines.extend(
        (0..draft.rows()).map(|index| editor_line(draft, index, index == cursor_row, column)),
    );
    if let Some(sharing) = app.draft_sharing() {
        lines.push(Line::from(""));
        lines.push(Line::styled(sharing, Style::new().fg(Color::Yellow)));
    }
    if let Some(problem) = app.draft_problem() {
        lines.push(Line::from(""));
        lines.push(Line::styled(problem, Style::new().fg(Color::Red)));
    }
    frame.render_widget(
        Paragraph::new(lines)
            .wrap(Wrap { trim: false })
            .block(block),
        area,
    );
}

fn editor_line(draft: &Draft, index: usize, current: bool, column: Column) -> Line<'static> {
    let picked = Style::new().add_modifier(Modifier::REVERSED);
    let pick = |on: bool| if current && on { picked } else { Style::new() };
    match draft.row(index) {
        Row::Minimum => Line::from(vec![
            Span::raw("minimum power  "),
            Span::styled(format!("{:>9}", percent(draft.min)), pick(true)),
        ]),
        Row::Point(point) => {
            let (temp, power) = draft.points.get(point).copied().unwrap_or_default();
            Line::from(vec![
                Span::raw(format!("point {:>2}  ", point.saturating_add(1))),
                Span::styled(
                    format!("{:>9}", celsius(temp)),
                    pick(column == Column::Temperature),
                ),
                Span::raw("  "),
                Span::styled(
                    format!("{:>9}", percent(power)),
                    pick(column == Column::Percent),
                ),
            ])
        }
    }
}

fn draw_plan(frame: &mut Frame, plan: &Plan, area: Rect) {
    let mut lines = vec![Line::styled(
        "this will be written to the device:",
        Style::new().add_modifier(Modifier::BOLD),
    )];
    for change in &plan.changes {
        lines.push(Line::from(format!("{}:", change.name)));
        lines.push(Line::styled(
            format!("  - {}", change.old),
            Style::new().fg(Color::Red),
        ));
        lines.push(Line::styled(
            format!("  + {}", change.new),
            Style::new().fg(Color::Green),
        ));
    }
    if let Some(sharing) = sharing_text(&plan.shared) {
        lines.push(Line::styled(sharing, Style::new().fg(Color::Yellow)));
    }
    if !plan.untouched_equal {
        lines.push(Line::styled(
            "bytes outside these changes would change too; this cannot be written from here",
            Style::new().fg(Color::Red),
        ));
    }
    lines.push(Line::from(""));
    lines.push(Line::from(
        "a backup of the current configuration is saved first",
    ));
    frame.render_widget(
        Paragraph::new(lines)
            .wrap(Wrap { trim: false })
            .block(Block::new().borders(Borders::ALL).title(" review ")),
        area,
    );
}

fn draw_live(frame: &mut Frame, state: &LiveState, area: Rect) {
    let now = Instant::now();
    let head_style = if state.is_stale(now) {
        Style::new().fg(Color::Yellow)
    } else {
        Style::new()
    };
    let [head, sensors, fans] = state.summary(now);
    frame.render_widget(
        Paragraph::new(vec![
            Line::styled(head, head_style),
            Line::from(sensors),
            Line::from(fans),
        ])
        .block(Block::new().borders(Borders::ALL).title(" live readings ")),
        area,
    );
}

fn draw_status(frame: &mut Frame, status: Option<&Status>, area: Rect) {
    let line = match status {
        Some(Status::Info(text)) => Line::styled(text.clone(), Style::new().fg(Color::Green)),
        Some(Status::Error(text)) => Line::styled(text.clone(), Style::new().fg(Color::Red)),
        None => Line::from(""),
    };
    frame.render_widget(Paragraph::new(line), area);
}

fn percent(hundredths: i64) -> String {
    format!("{:.2} %", hundredths as f64 / 100.0)
}

fn celsius(hundredths: i64) -> String {
    format!("{:.2} °C", hundredths as f64 / 100.0)
}
