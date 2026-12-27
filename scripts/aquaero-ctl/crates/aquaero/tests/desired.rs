// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects,
    clippy::panic
)]

use aquaero::curve::{FanMode, Point};
use aquaero::desired::{DesiredError, DesiredState, Mode};

const EXAMPLE: &str = r#"{"device_serial":null,"mode":"check","fans":{"4":{"sensor":1,"min_percent":30,"points":[{"temp":30,"percent":30},{"temp":45,"percent":100}]}}}"#;

fn one_fan(key: &str) -> String {
    format!(r#"{{"fans":{{"{key}":{{"sensor":1,"min_percent":30,"points":[]}}}}}}"#)
}

#[test]
fn example_parses_and_yields_the_curve() {
    let state = DesiredState::from_json(EXAMPLE).unwrap();
    assert_eq!(state.mode, Mode::Check);
    assert_eq!(state.device_serial, None);
    let curves = state.curves().unwrap();
    assert_eq!(curves.len(), 1);
    let curve = &curves[0];
    assert_eq!(curve.controller, None);
    assert_eq!(curve.mode, None);
    assert_eq!(curve.fan, 4);
    assert_eq!(curve.sensor, 1);
    assert_eq!(curve.min_percent, 30.0);
    assert_eq!(
        curve.points,
        vec![
            Point {
                temp: 30.0,
                percent: 30.0
            },
            Point {
                temp: 45.0,
                percent: 100.0
            }
        ]
    );
}

#[test]
fn mode_and_serial_default_when_absent() {
    let state = DesiredState::from_json(&one_fan("4")).unwrap();
    assert_eq!(state.mode, Mode::Apply);
    assert_eq!(state.device_serial, None);
}

#[test]
fn serial_is_read_when_present() {
    let text = r#"{"device_serial":"1234","mode":"apply","fans":{}}"#;
    let state = DesiredState::from_json(text).unwrap();
    assert_eq!(state.device_serial.as_deref(), Some("1234"));
    assert_eq!(state.mode, Mode::Apply);
}

#[test]
fn unknown_fields_and_modes_are_parse_errors() {
    let cases = [
        r#"{"fans":{},"extra":1}"#,
        r#"{"fans":{"4":{"sensor":1,"min_percent":30,"points":[],"extra":2}}}"#,
        r#"{"mode":"destroy","fans":{}}"#,
        "not json",
    ];
    for text in cases {
        let err = DesiredState::from_json(text).unwrap_err();
        assert!(matches!(err, DesiredError::Parse { .. }), "{text}: {err:?}");
    }
}

#[test]
fn empty_fans_is_no_fans() {
    let state = DesiredState::from_json(r#"{"fans":{}}"#).unwrap();
    let err = state.curves().unwrap_err();
    assert!(matches!(err, DesiredError::NoFans));
}

#[test]
fn every_fan_is_read_in_fan_order_with_its_controller_and_mode() {
    let text = r#"{"fans":{
        "4":{"sensor":1,"min_percent":30,"points":[]},
        "10":{"sensor":2,"min_percent":30,"points":[]},
        "1":{"sensor":3,"controller":2,"mode":"power","min_percent":25,"points":[]}}}"#;
    let curves = DesiredState::from_json(text).unwrap().curves().unwrap();
    let fans: Vec<usize> = curves.iter().map(|c| c.fan).collect();
    assert_eq!(fans, [1, 4, 10]);
    assert_eq!(curves[0].sensor, 3);
    assert_eq!(curves[0].controller, Some(2));
    assert_eq!(curves[0].mode, Some(FanMode::Power));
    assert_eq!(curves[1].mode, None);
}

#[test]
fn an_unknown_mode_is_a_parse_error() {
    let text = r#"{"fans":{"1":{"sensor":1,"mode":"speed","min_percent":30,"points":[]}}}"#;
    let err = DesiredState::from_json(text).unwrap_err();
    assert!(matches!(err, DesiredError::Parse { .. }), "{err:?}");
}

#[test]
fn bad_fan_keys_name_the_key() {
    for key in ["x", "", "0", "-1"] {
        let err = DesiredState::from_json(&one_fan(key))
            .unwrap()
            .curves()
            .unwrap_err();
        match &err {
            DesiredError::BadFanKey { key: got } => assert_eq!(got, key),
            other => panic!("key {key:?}: {other:?}"),
        }
        assert!(err.to_string().contains(&format!("{key:?}")), "{err}");
    }
}

#[test]
fn parse_error_text_names_the_cause() {
    let err = DesiredState::from_json(r#"{"mode":"destroy","fans":{}}"#).unwrap_err();
    assert!(err.to_string().contains("destroy"), "{err}");
}
