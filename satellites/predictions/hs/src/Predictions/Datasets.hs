-- | The data the predictions are made and checked with: where each set
-- comes from and what its columns mean. The code that reads each is named
-- with it; the scripts in src/ download them.
module Predictions.Datasets
  ( datasets
  , spaceWeather, solarIndices, stormTemperature, gravityField
  , preciseOrbits, measuredDensity, thinnedDensity, publishedElements
  ) where

import Table.Dataset

-- | All of them, in the order they are described.
datasets :: [Dataset]
datasets =
  [ preciseOrbits, measuredDensity, thinnedDensity, spaceWeather, solarIndices, stormTemperature
  , gravityField, publishedElements ]

-- | Where the terms have not been looked up yet.
unchecked :: String
unchecked = "not checked yet: see the publisher's site"

tuGraz :: Source
tuGraz = Source
  { publisher = "Institute of Geodesy, TU Graz (ITSG)"
  , url = "https://ftp.tugraz.at/pub/ITSG/satelliteOrbitProducts/operational"
  , licence = unchecked
  , citation = ""
  }

-- | The files as TU Graz gives them. The programs read them through
-- src/export_cases.py, which writes each case's truth.txt for
-- 'Predictions.Case.loadCase' (every 5 minutes; seconds from the cut-off,
-- position and velocity, without the accelerations), and through
-- src/export_check.py for the checks against Orekit.
preciseOrbits :: Dataset
preciseOrbits = Dataset
  { name = "precise orbits"
  , about = "where a satellite was, from its GPS receiver; the truth predictions are compared with"
  , source = tuGraz
  , format = "text, one file per satellite and day; a header, then one line per 10 s"
  , columns =
      [ column "time" "MJD" "GPS time, as a modified Julian day"
      , column "x, y, z" "m" "position among the stars (GCRF)"
      , column "vx, vy, vz" "m/s" "velocity (GCRF)"
      , column "ax, ay, az" "m/s²" "acceleration (zero in these files)"
      ]
  }

measuredDensity :: Dataset
measuredDensity = Dataset
  { name = "measured density"
  , about = "the density of the air the satellite flew through, from its accelerometer"
  , source = tuGraz
  , format = "text, one file per satellite and month; CHAMP, GRACE, GRACE-FO"
  , columns =
      [ column "time" "MJD" "GPS time"
      , column "longitude, latitude" "°" "where"
      , column "height" "m" "above the ellipsoid"
      , column "local time" "h" "solar time at the place"
      , column "density" "kg/m³" "of the air (no wind correction)"
      ]
  }

-- | Read by 'Predictions.Measured.readMeasured'.
thinnedDensity :: Dataset
thinnedDensity = measuredDensity
  { name = "thinned density"
  , about = "every 10th minute of the measured density, one file per satellite (src/thin_density.sh)"
  , format = "text, one line per point, in the columns of the measured density"
  }

-- | Read by 'Predictions.Weather.readWeather'.
spaceWeather :: Dataset
spaceWeather = Dataset
  { name = "space weather"
  , about = "how strongly the Sun heats the upper air, day by day, measured and forecast"
  , source = Source
      { publisher = "CelesTrak, from Penticton (F10.7) and GFZ Potsdam (Kp, ap)"
      , url = "https://celestrak.org/SpaceData/SW-All.txt"
      , licence = unchecked
      , citation = ""
      }
  , format = "CSSI 1.2: fixed-width text; observed days, then predicted days, then predicted months"
  , columns =
      [ column "date" "" "year, month, day (UTC)"
      , column "Kp" "" "magnetic disturbance for each 3 hours, 0 to 9, in tenths"
      , column "Kp sum" "" "of the day's eight values"
      , column "ap" "2 nT" "the same as Kp on a linear scale, for each 3 hours"
      , column "Ap" "2 nT" "the day's mean ap"
      , column "F10.7" "sfu" "the Sun's radio flux at 10.7 cm, as observed (10⁻²² W/m²/Hz)"
      , column "F10.7 81-day" "sfu" "its mean over 81 days centred on the day"
      ]
  }

spaceEnvironment :: String -> Source
spaceEnvironment file = Source
  { publisher = "Space Environment Technologies"
  , url = "https://sol.spacenvironment.net/JB2008/indices/" ++ file
  , licence = unchecked
  , citation = "Bowman et al., A new empirical thermospheric density model JB2008, AIAA 2008-6438"
  }

-- | Read by 'Predictions.SolarIndices.readSolarIndices'.
solarIndices :: Dataset
solarIndices = Dataset
  { name = "solar indices (SOLFSMY)"
  , about = "four measures of the Sun's ultraviolet light, for the JB2008 density model"
  , source = spaceEnvironment "SOLFSMY.TXT"
  , format = "text, one line per day; comment lines start with #"
  , columns =
      [ column "YYYY DDD" "" "year and day of the year"
      , column "JulianDay" "JD" "the same day"
      , column "F10, F81c" "sfu" "radio flux at 10.7 cm, and its 81-day centred mean"
      , column "S10, S81c" "sfu" "extreme ultraviolet (26-34 nm), as F10.7 would be"
      , column "M10, M81c" "sfu" "the Mg II line, as F10.7 would be"
      , column "Y10, Y81c" "sfu" "X-rays and Lyman-alpha, as F10.7 would be"
      , column "Ssrc" "" "where each value comes from"
      ]
  }

-- | Read by 'Predictions.SolarIndices.readSolarIndices'.
stormTemperature :: Dataset
stormTemperature = Dataset
  { name = "storm temperature (DTCFILE)"
  , about = "how much magnetic storms warm the upper air, hour by hour, for JB2008"
  , source = spaceEnvironment "DTCFILE.TXT"
  , format = "text, one line per day"
  , columns =
      [ column "DTC" "" "the word DTC"
      , column "YYYY DDD" "" "year and day of the year"
      , column "dTc" "K" "24 values, one for each hour (UTC)"
      ]
  }

-- | Read by 'Predictions.Gravity.readField'.
gravityField :: Dataset
gravityField = Dataset
  { name = "gravity field (EIGEN-6S)"
  , about = "the Earth's gravity, as coefficients of spherical harmonics that change slowly with time"
  , source = Source
      { publisher = "GFZ Potsdam and GRGS Toulouse, through ICGEM"
      , url = "https://icgem.gfz-potsdam.de/"
      , licence = unchecked
      , citation = ""
      }
  , format = "ICGEM: a header (GM, radius), then one line per term"
  , columns =
      [ column "key" "" "gfc (fixed), gfct (at a date), trnd (trend), acos/asin (yearly waves)"
      , column "n, m" "" "degree and order"
      , column "C, S" "" "normalised coefficients (per year for trnd)"
      , column "date or period" "" "yyyymmdd for gfct, years for acos/asin"
      ]
  }

publishedElements :: Dataset
publishedElements = Dataset
  { name = "published orbital elements"
  , about = "the element sets the US Space Force publishes for each object, for SGP4, as they were issued"
  , source = Source
      { publisher = "Space-Track (USSPACECOM)"
      , url = "https://www.space-track.org/ (class gp_history; needs an account)"
      , licence = "may be passed on with the citation"
      , citation = "Data from USSPACECOM, www.space-track.org"
      }
  , format = "JSON, one OMM record per element set"
  , columns =
      [ column "EPOCH" "UTC" "the time the elements are for"
      , column "CREATION_DATE" "UTC" "when they were published"
      , column "MEAN_MOTION" "rev/day" "turns per day"
      , column "ECCENTRICITY" "" "how elliptical"
      , column "INCLINATION, RA_OF_ASC_NODE, ARG_OF_PERICENTER, MEAN_ANOMALY" "°" "the orbit's angles"
      , column "BSTAR" "1/earth radii" "drag"
      ]
  }
