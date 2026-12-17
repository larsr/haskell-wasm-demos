// Speed of Vallado's reference C++ SGP4 (SGP4.cpp/SGP4.h as kept in the
// satellite.js repository), on the same input and times as Bench.hs.
//
// Usage: bench ELEMENTS JD0 STEPS STEP_MINUTES
// With DUMP set in the environment it prints each satellite's position at
// JD0 instead.
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include "SGP4.h"

// The epoch as satellite.js computes it (days2mdhms, then jday), so that all
// implementations start from the same Julian date.
static double julianFromYearDays(int year, double days) {
  int lmonth[12] = {31, (year % 4 == 0) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
  int dayofyr = (int)std::floor(days);
  int i = 1, inttemp = 0;
  while (dayofyr > inttemp + lmonth[i - 1] && i < 12) { inttemp += lmonth[i - 1]; i += 1; }
  int mon = i, day = dayofyr - inttemp;
  double temp = (days - dayofyr) * 24.0;
  int hr = (int)std::floor(temp);
  temp = (temp - hr) * 60.0;
  int minute = (int)std::floor(temp);
  double sec = (temp - minute) * 60.0;
  return 367.0 * year - std::floor(7 * (year + std::floor((mon + 9) / 12.0)) * 0.25) +
         std::floor(275 * mon / 9.0) + day + 1721013.5 +
         ((sec / 60.0 + minute) / 60.0 + hr) / 24.0;
}

static double seconds() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

int main(int argc, char **argv) {
  if (argc != 5) { std::fprintf(stderr, "usage: bench ELEMENTS JD0 STEPS STEP_MINUTES\n"); return 1; }
  double jd0 = std::atof(argv[2]);
  int steps = std::atoi(argv[3]);
  double stepDays = std::atof(argv[4]) / 1440.0;
  std::ifstream in(argv[1]);
  struct Line { long norad; double f[9]; };
  std::vector<Line> lines;
  for (std::string l; std::getline(in, l);) {
    if (l.empty()) continue;
    std::istringstream ss(l);
    Line x;
    ss >> x.norad;
    for (double &v : x.f) ss >> v;
    lines.push_back(x);
  }

  const double pi = 3.14159265358979323846, deg2rad = pi / 180.0, xpdotp = 1440.0 / (2.0 * pi);
  double t0 = seconds();
  std::vector<elsetrec> sats(lines.size());
  std::vector<double> epochs(lines.size());
  for (size_t k = 0; k < lines.size(); k++) {
    long norad = lines[k].norad;
    int year = (int)lines[k].f[0];
    double days = lines[k].f[1], bstar = lines[k].f[2], ecc = lines[k].f[3], argp = lines[k].f[4],
           incl = lines[k].f[5], ma = lines[k].f[6], n = lines[k].f[7], node = lines[k].f[8];
    double jd = julianFromYearDays(year, days);
    epochs[k] = jd;
    char satn[9];
    std::snprintf(satn, sizeof satn, "%ld", norad % 100000000);
    SGP4Funcs::sgp4init(wgs72, 'i', satn, jd - 2433281.5, bstar, 0, 0, ecc, argp * deg2rad,
                        incl * deg2rad, ma * deg2rad, n / xpdotp, node * deg2rad, sats[k]);
  }
  double t1 = seconds();
  if (std::getenv("DUMP")) {
    for (size_t k = 0; k < sats.size(); k++) {
      double r[3], v[3];
      if (SGP4Funcs::sgp4(sats[k], (jd0 - epochs[k]) * 1440.0, r, v) && sats[k].error == 0)
        std::printf("%ld 0 %.17g %.17g %.17g\n", lines[k].norad, r[0], r[1], r[2]);
      else
        std::printf("%ld err\n", lines[k].norad);
    }
    return 0;
  }
  double checksum = 0;
  long errors = 0;
  for (int s = 0; s < steps; s++) {
    double jd = jd0 + s * stepDays;
    for (size_t k = 0; k < sats.size(); k++) {
      double r[3], v[3];
      if (SGP4Funcs::sgp4(sats[k], (jd - epochs[k]) * 1440.0, r, v) && sats[k].error == 0)
        checksum += r[0] + r[1] + r[2];
      else
        errors++;
    }
  }
  double t2 = seconds();
  long calls = (long)sats.size() * steps;
  std::printf("satellites %zu, times %d, propagations %ld\n", sats.size(), steps, calls);
  std::printf("init        %10.3f ms  (%.3f us per satellite)\n", (t1 - t0) * 1e3, (t1 - t0) * 1e6 / sats.size());
  std::printf("propagate   %10.3f ms  (%.1f ns per call, %.2f million calls/s)\n", (t2 - t1) * 1e3,
              (t2 - t1) * 1e9 / calls, calls / (t2 - t1) / 1e6);
  std::printf("checksum    %.6f km, errors %ld\n", checksum, errors);
}
