//! Speed of the Rust `sgp4` crate (2.4, MIT) on the same input and times as
//! Bench.hs: WGS-72 constants and the IAU sidereal time, as in satellite.js's
//! "improved" mode, so that the results can be compared.
//!
//! Usage: sgp4-bench ELEMENTS JD0 STEPS STEP_MINUTES
//! With DUMP set in the environment it prints each satellite's position at
//! JD0 instead.
use std::time::Instant;

/// The Julian date of an epoch given as year and fractional day of the year,
/// through calendar date and time as satellite.js does.
fn julian_from_year_days(year: i32, days: f64) -> f64 {
    let leap = year % 4 == 0;
    let lmonth = [31, if leap { 29 } else { 28 }, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    let dayofyr = days.floor() as i32;
    let (mut i, mut inttemp) = (1usize, 0);
    while dayofyr > inttemp + lmonth[i - 1] && i < 12 {
        inttemp += lmonth[i - 1];
        i += 1;
    }
    let mon = i as i32;
    let day = dayofyr - inttemp;
    let mut temp = (days - dayofyr as f64) * 24.0;
    let hr = temp.floor();
    temp = (temp - hr) * 60.0;
    let minute = temp.floor();
    let sec = (temp - minute) * 60.0;
    367.0 * year as f64 - (7.0 * (year as f64 + ((mon + 9) as f64 / 12.0).floor()) * 0.25).floor()
        + (275.0 * mon as f64 / 9.0).floor()
        + day as f64
        + 1721013.5
        + ((sec / 60.0 + minute) / 60.0 + hr) / 24.0
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let jd0: f64 = args[2].parse().unwrap();
    let steps: usize = args[3].parse().unwrap();
    let step_days = args[4].parse::<f64>().unwrap() / 1440.0;
    let text = std::fs::read_to_string(&args[1]).unwrap();
    let lines: Vec<Vec<f64>> = text
        .lines()
        .filter(|l| !l.is_empty())
        .map(|l| l.split_whitespace().map(|w| w.parse().unwrap()).collect())
        .collect();

    let t0 = Instant::now();
    let mut sats = Vec::new(); // (constants or none, epoch Julian date)
    for f in &lines {
        let (year, days, bstar, ecc, argp, incl, ma, n, node) = (f[1] as i32, f[2], f[3], f[4], f[5], f[6], f[7], f[8], f[9]);
        let jd = julian_from_year_days(year, days);
        let rad = std::f64::consts::PI / 180.0;
        let constants = sgp4::Orbit::from_kozai_elements(&sgp4::WGS72, incl * rad, node * rad, ecc, argp * rad, ma * rad, n * (std::f64::consts::PI / 720.0))
            .ok()
            .and_then(|orbit| sgp4::Constants::new(sgp4::WGS72, sgp4::iau_epoch_to_sidereal_time, (jd - 2451545.0) / 365.25, bstar, orbit).ok());
        sats.push((constants, jd));
    }
    let t1 = Instant::now();
    if std::env::var_os("DUMP").is_some() {
        for (f, (constants, epoch)) in lines.iter().zip(&sats) {
            match constants.as_ref().map(|c| c.propagate(sgp4::MinutesSinceEpoch((jd0 - epoch) * 1440.0))) {
                Some(Ok(p)) => println!("{} 0 {:e} {:e} {:e}", f[0], p.position[0], p.position[1], p.position[2]),
                _ => println!("{} err", f[0]),
            }
        }
        return;
    }
    let (mut checksum, mut errors) = (0.0f64, 0u64);
    for s in 0..steps {
        let jd = jd0 + s as f64 * step_days;
        for (constants, epoch) in &sats {
            match constants.as_ref().map(|c| c.propagate(sgp4::MinutesSinceEpoch((jd - epoch) * 1440.0))) {
                Some(Ok(p)) => checksum += p.position[0] + p.position[1] + p.position[2],
                _ => errors += 1,
            }
        }
    }
    let t2 = Instant::now();
    let calls = sats.len() * steps;
    let (init, prop) = ((t1 - t0).as_secs_f64(), (t2 - t1).as_secs_f64());
    println!("satellites {}, times {}, propagations {}", sats.len(), steps, calls);
    println!("init        {:10.3} ms  ({:.3} us per satellite)", init * 1e3, init * 1e6 / sats.len() as f64);
    println!("propagate   {:10.3} ms  ({:.1} ns per call, {:.2} million calls/s)", prop * 1e3, prop * 1e9 / calls as f64, calls as f64 / prop / 1e6);
    println!("checksum    {:.6} km, errors {}", checksum, errors);
}
