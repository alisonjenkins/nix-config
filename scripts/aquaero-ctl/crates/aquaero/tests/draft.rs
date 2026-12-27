// Panicking on a bad value is the correct failure inside a test.
#![allow(clippy::unwrap_used, clippy::indexing_slicing)]

//! Setting a draft's values directly, as a dragged plot point does.

use aquaero::curve::{FanCurve, Point};
use aquaero::editor::draft::Draft;

fn draft() -> Draft {
    Draft::from_curve(&FanCurve {
        fan: 4,
        sensor: 1,
        controller: None,
        mode: None,
        min_percent: 35.0,
        points: vec![
            Point {
                temp: 30.0,
                percent: 35.0,
            },
            Point {
                temp: 40.0,
                percent: 60.0,
            },
            Point {
                temp: 50.0,
                percent: 100.0,
            },
        ],
    })
}

#[test]
fn a_point_set_directly_snaps_to_the_editor_steps() {
    let mut draft = draft();
    draft.set_point(1, 42.27, 63.6);
    assert_eq!(draft.points[1], (4250, 6400));
}

#[test]
fn a_point_set_directly_stays_within_0_to_100() {
    let mut draft = draft();
    draft.set_point(2, 140.0, -5.0);
    assert_eq!(draft.points[2], (10_000, 0));
}

#[test]
fn a_point_that_does_not_exist_changes_nothing() {
    let mut draft = draft();
    let before = draft.clone();
    draft.set_point(7, 10.0, 10.0);
    assert_eq!(draft, before);
}

#[test]
fn the_minimum_set_directly_snaps_and_stays_in_range() {
    let mut draft = draft();
    draft.set_min(22.4);
    assert_eq!(draft.min, 2200);
    draft.set_min(250.0);
    assert_eq!(draft.min, 10_000);
}
