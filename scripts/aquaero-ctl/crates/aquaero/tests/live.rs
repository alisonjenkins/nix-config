// Panicking on a bad fixture is the correct failure inside a test.
#![allow(
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::arithmetic_side_effects
)]

use aquaero::live::{
    decode, encode, sample_readings, LiveError, Supply, MIN_STATUS_LEN, STATUS_REPORT_ID,
    STATUS_REPORT_LEN,
};

/// A report with the fields placed by hand at the driver's offsets, so the
/// decoder is not only checked against its own encoder.
fn hand_built() -> Vec<u8> {
    let mut report = vec![0u8; STATUS_REPORT_LEN];
    report[0] = STATUS_REPORT_ID;
    let mut put = |offset: usize, value: u16| {
        report[offset..offset + 2].copy_from_slice(&value.to_be_bytes());
    };
    put(0x07, 21998);
    put(0x09, 56576);
    put(0x0b, 2104);
    for i in 0..8 {
        put(0x65 + i * 2, 0x7fff);
        put(0x85 + i * 2, 0x7fff);
    }
    for i in 0..4 {
        put(0x95 + i * 2, 0x7fff);
    }
    put(0x65, 3529);
    put(0x67, 2150);
    put(0x18b, 897);
    put(0x18b + 4, 1208);
    put(0x18b + 6, 12);
    put(0x18b + 8, 34);
    put(0x167 + 4, 1199);
    report
}

#[test]
fn decodes_fields_at_the_driver_offsets() {
    let readings = decode(&hand_built()).unwrap();
    assert_eq!(readings.serial, "21998-56576");
    assert_eq!(readings.firmware, 2104);
    assert_eq!(readings.sensors[0], Some(3529));
    assert_eq!(readings.sensors[1], Some(2150));
    assert_eq!(readings.sensors[2], None);
    assert!(readings.virtual_sensors.iter().all(Option::is_none));
    assert!(readings.calculated_sensors.iter().all(Option::is_none));
    let fan4 = readings.fans[3];
    assert_eq!(
        (
            fan4.rpm,
            fan4.volts_hundredths,
            fan4.milliamps,
            fan4.watts_hundredths
        ),
        (897, 1208, 12, 34)
    );
    assert_eq!(readings.fans[0].volts_hundredths, 1199);
    assert_eq!(readings.supply(), Supply::Present);
}

#[test]
fn encode_round_trips() {
    for supplied in [true, false] {
        let readings = sample_readings(supplied);
        assert_eq!(decode(&encode(&readings)).unwrap(), readings);
    }
}

#[test]
fn all_outputs_at_zero_volts_means_no_supply() {
    assert_eq!(sample_readings(false).supply(), Supply::NotDetected);
    assert_eq!(sample_readings(true).supply(), Supply::Present);
}

#[test]
fn rejects_another_report_id() {
    let mut report = hand_built();
    report[0] = 0x02;
    assert_eq!(decode(&report), Err(LiveError::WrongReport { got: 0x02 }));
    assert_eq!(decode(&[]), Err(LiveError::WrongReport { got: 0 }));
}

#[test]
fn rejects_the_short_report_id_1_of_the_consumer_control_interface() {
    // Interface 1 also sends report id 1, as two bytes of key state.
    assert_eq!(
        decode(&[STATUS_REPORT_ID, 0x00, 0x00]),
        Err(LiveError::TooShort { got: 3 })
    );
    let report = hand_built();
    assert_eq!(
        decode(&report[..MIN_STATUS_LEN - 1]),
        Err(LiveError::TooShort {
            got: MIN_STATUS_LEN - 1
        })
    );
    assert!(decode(&report[..MIN_STATUS_LEN]).is_ok());
}

#[test]
fn text_lists_supply_connected_sensors_and_fans() {
    let text = decode(&hand_built()).unwrap().render_text();
    assert!(text.starts_with("aquaero 21998-56576 firmware 2104: 12 V present"));
    assert!(text.contains("Sensor 1: 35.29 °C"));
    assert!(text.contains("Sensor 2: 21.50 °C"));
    assert!(!text.contains("Sensor 3"));
    assert!(text.contains("Fan 4: 897 rpm, 12.08 V, 12 mA, 0.34 W"));
}

#[test]
fn json_gives_units_and_nulls() {
    let value = decode(&hand_built()).unwrap().to_json();
    assert_eq!(value["supply"], "present");
    assert_eq!(value["sensors_c"][0], 35.29);
    assert!(value["sensors_c"][2].is_null());
    assert_eq!(value["fans"][3]["rpm"], 897);
    assert_eq!(value["fans"][3]["volts"], 12.08);
    let standby = sample_readings(false).to_json();
    assert_eq!(standby["supply"], "not_detected");
}
