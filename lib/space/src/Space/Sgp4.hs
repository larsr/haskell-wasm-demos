-- | SGP4, the model that goes with the orbital elements published for
-- satellites (two-line elements, or the same numbers as OMM JSON). Given the
-- elements and a time it gives position and velocity in the TEME frame.
--
-- A port of satellite.js 7.2 (MIT licence, https://github.com/shashwatak/satellite-js),
-- which is itself a port of David Vallado's reference implementation (Vallado,
-- Crawford, Hujsak and Kelso, "Revisiting Spacetrack Report #3", AIAA 2006-6753).
-- Constants are WGS-72, as in the reference. Names follow the reference so
-- that the two can be read side by side.
--
-- Strict: every binding is evaluated where it is defined. The numbers are
-- the same, but the WebAssembly build runs 2.4 times as fast (the native
-- build 1.1 times), because no thunks are built for the many intermediate
-- values and tuples in the where clauses.
{-# LANGUAGE Strict #-}

module Space.Sgp4
  ( Elements (..)
  , OpsMode (..)
  , Satrec
  , Sgp4Error (..)
  , sgp4init
  , sgp4
  , isDeepSpace
  , meanMotion
  , epochFromYearDays
  , julianFromYearDays
  , fromOmm
  , gstime
  , earthRadius
  , fmod
  ) where

import Time (Date (..), dayOf, isLeapYear, modifiedJulianDay)

--------------------------------------------------------------------------------
-- Constants (WGS-72)

earthRadius, mu, xke, vkmpersec, j2, j3, j4, j3oj2, x2o3, twoPi :: Double
earthRadius = 6378.135 -- km
mu = 398600.8 -- km³/s²
xke = 60.0 / sqrt (earthRadius * earthRadius * earthRadius / mu)
vkmpersec = earthRadius * xke / 60.0
j2 = 0.001082616
j3 = -0.00000253881
j4 = -0.00000165597
j3oj2 = j3 / j2
x2o3 = 2.0 / 3.0
twoPi = 2 * pi

-- | The C library's fmod and atan2, so that results match the reference to
-- the last bit (Haskell's own `mod'` and `atan2` round differently).
foreign import ccall unsafe "fmod" fmod :: Double -> Double -> Double
foreign import ccall unsafe "atan2" catan2 :: Double -> Double -> Double

--------------------------------------------------------------------------------
-- Input and state

-- | Mean elements at the epoch, in the units SGP4 uses.
data Elements = Elements
  { elEpoch :: !Double -- ^ days since 1949-12-31 00:00 UT (Julian date - 2433281.5)
  , elBstar :: !Double -- ^ drag term, 1/earth radii
  , elEcco :: !Double -- ^ eccentricity
  , elArgpo :: !Double -- ^ argument of perigee, radians
  , elInclo :: !Double -- ^ inclination, radians
  , elMo :: !Double -- ^ mean anomaly, radians
  , elNo :: !Double -- ^ mean motion, radians per minute (Kozai)
  , elNodeo :: !Double -- ^ right ascension of the ascending node, radians
  }

-- | 'Improved' is what satellite.js and current software use; 'Afspc' is
-- the original Air Force behaviour.
data OpsMode = Improved | Afspc
  deriving (Eq)

data Sgp4Error
  = MeanEccentricityOutOfRange -- 1
  | MeanMotionBelowZero -- 2
  | PerturbedEccentricityOutOfRange -- 3
  | SemiLatusRectumBelowZero -- 4
  | Decayed -- 6
  deriving (Eq, Show)

-- | Everything sgp4init works out once, for fast propagation later.
data Satrec = Satrec
  { isimp :: !Bool
  , opsMode :: !OpsMode
  , deep :: !(Maybe Deep) -- ^ for orbits of 225 minutes or more
  , bstar, ecco, argpo, inclo, mo, no, nodeo :: !Double
  , aycof, con41, cc1, cc4, cc5, d2, d3, d4, delmo, eta :: !Double
  , argpdot, omgcof, sinmao, t2cof, t3cof, t4cof, t5cof :: !Double
  , x1mth2, x7thm1, mdot, nodedot, xlcof, xmcof, nodecf :: !Double
  , gsto :: !Double
  }

-- | Mean motion, radians per minute (2π divided by this is the period).
meanMotion :: Satrec -> Double
meanMotion = no

isDeepSpace :: Satrec -> Bool
isDeepSpace s = case deep s of
  Just _ -> True
  Nothing -> False

-- | What the deep-space part (SDP4) works out once: the Sun's and Moon's
-- periodic terms (from dscom) and the resonance terms (from dsinit).
data Deep = Deep
  { e3, ee2, se2, se3, sgh2, sgh3, sgh4, sh2, sh3, si2, si3, sl2, sl3, sl4 :: !Double
  , xgh2, xgh3, xgh4, xh2, xh3, xi2, xi3, xl2, xl3, xl4, zmol, zmos :: !Double
  , irez :: !Int -- ^ 0 none, 1 one-day (geosynchronous), 2 half-day resonance
  , d2201, d2211, d3210, d3222, d4410, d4422, d5220, d5232, d5421, d5433 :: !Double
  , dedt, didt, dmdt, dnodt, domdt, del1, del2, del3, xfact, xlamo :: !Double
  }

--------------------------------------------------------------------------------
-- Time

-- | Julian date from a calendar date and time of day.
--
-- Not as in the reference: its jday counts the days as 367 * year minus
-- 7/4 * year plus ..., which leaves out the rule for whole centuries and is
-- right only from March 1900 to February 2100. Here the days follow the
-- Gregorian calendar. Between those dates the two agree to the last bit,
-- because the whole days are added up before the half day and the time of
-- day, in the same order as there.
jday :: Int -> Int -> Int -> Int -> Int -> Double -> Double
jday year mon day hr minute sec =
  fromIntegral (modifiedJulianDay (dayOf (Date year mon day)) + 678987) -- days from JD 1721013.5
    + 1721013.5
    + ((sec / 60.0 + fromIntegral minute) / 60.0 + fromIntegral hr) / 24.0

-- | The epoch as SGP4 wants it, from a year and a fractional day of the year
-- (1.0 is January 1st, 00:00), going through calendar date and time as the
-- reference does, so that rounding is the same.
epochFromYearDays :: Int -> Double -> Double
epochFromYearDays year days = julianFromYearDays year days - 2433281.5

-- | The Julian date of an epoch given as year and fractional day of the year.
julianFromYearDays :: Int -> Double -> Double
julianFromYearDays year days = jday year mon day hr minute sec
  where
    -- the reference has a leap year whenever year `mod` 4 == 0, which is
    -- wrong for 1900 and 2100; for the years elements can have (1957-2056)
    -- the two rules agree
    lmonth = [31, if isLeapYear year then 29 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    dayofyr = floor days :: Int
    (mon, inttemp) = month 1 0
    month i acc
      | i < 12 && dayofyr > acc + lmonth !! (i - 1) = month (i + 1) (acc + lmonth !! (i - 1))
      | otherwise = (i, acc)
    day = dayofyr - inttemp
    h = (days - fromIntegral dayofyr) * 24.0
    hr = floor h :: Int
    m = (h - fromIntegral hr) * 60.0
    minute = floor m :: Int
    sec = (m - fromIntegral minute) * 60.0

-- | Greenwich mean sidereal time (IAU-82), radians, from a Julian date (UT1).
gstime :: Double -> Double
gstime jdut1 = if temp < 0 then temp + twoPi else temp
  where
    tut1 = (jdut1 - 2451545.0) / 36525.0
    seconds =
      -6.2e-6 * tut1 * tut1 * tut1
        + 0.093104 * tut1 * tut1
        + (876600.0 * 3600 + 8640184.812866) * tut1
        + 67310.54841
    temp = fmod (seconds * (pi / 180) / 240.0) twoPi

-- | Elements from the numbers in an OMM record (CelesTrak's JSON): year and
-- day of year of the epoch, BSTAR, eccentricity, argument of perigee,
-- inclination, mean anomaly (degrees), mean motion (revolutions per day),
-- right ascension of the node (degrees). Also returns the epoch's Julian
-- date. Converted exactly as satellite.js's json2satrec does.
fromOmm :: Int -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> (Elements, Double)
fromOmm year days bstar0 ecc argp incl meanAnomaly revPerDay node =
  ( Elements
      { elEpoch = jd - 2433281.5
      , elBstar = bstar0
      , elEcco = ecc
      , elArgpo = argp * deg2rad
      , elInclo = incl * deg2rad
      , elMo = meanAnomaly * deg2rad
      , elNo = revPerDay / xpdotp
      , elNodeo = node * deg2rad
      }
  , jd
  )
  where
    jd = julianFromYearDays year days
    deg2rad = pi / 180.0
    xpdotp = 1440.0 / (2.0 * pi)

--------------------------------------------------------------------------------
-- Initialisation

sgp4init :: OpsMode -> Elements -> Satrec
sgp4init opsmode el =
  Satrec
    { isimp = isimp0
    , opsMode = opsmode
    , deep =
        if isDeep
          then
            Just $
              dsinit
                (dscom epoch ecc (elArgpo el) 0 (elInclo el) (elNodeo el) no')
                (elInclo el)
                gsto' (elMo el) mdot' no' (elNodeo el) nodedot' (argpdot' + nodedot') ecc eccsq (elArgpo el)
          else Nothing
    , bstar = elBstar el
    , ecco = ecc
    , argpo = elArgpo el
    , inclo = elInclo el
    , mo = elMo el
    , no = no'
    , nodeo = elNodeo el
    , aycof = -0.5 * j3oj2 * sinio
    , con41
    , cc1
    , cc4
    , cc5
    , d2 = d2'
    , d3 = d3'
    , d4 = d4'
    , delmo = delmotemp * delmotemp * delmotemp
    , eta
    , argpdot = argpdot'
    , omgcof = elBstar el * cc3 * cos (elArgpo el)
    , sinmao = sin (elMo el)
    , t2cof = 1.5 * cc1
    , t3cof = t3cof'
    , t4cof = t4cof'
    , t5cof = t5cof'
    , x1mth2
    , x7thm1 = 7.0 * cosio2 - 1.0
    , mdot = mdot'
    , nodedot = nodedot'
    , xlcof =
        if abs (cosio + 1.0) > 1.5e-12
          then -0.25 * j3oj2 * sinio * (3.0 + 5.0 * cosio) / (1.0 + cosio)
          else -0.25 * j3oj2 * sinio * (3.0 + 5.0 * cosio) / 1.5e-12
    , xmcof = if ecc > 1.0e-4 then -x2o3 * coef * elBstar el / eeta else 0
    , nodecf = 3.5 * omeosq * xhdot1 * cc1
    , gsto = gsto'
    }
  where
    ecc = elEcco el
    epoch = elEpoch el

    -- initl
    eccsq = ecc * ecc
    omeosq = 1.0 - eccsq
    rteosq = sqrt omeosq
    cosio = cos (elInclo el)
    cosio2 = cosio * cosio
    ak = (xke / elNo el) ** x2o3
    d1 = 0.75 * j2 * (3.0 * cosio2 - 1.0) / (rteosq * omeosq)
    delPrime0 = d1 / (ak * ak)
    adel = ak * (1.0 - delPrime0 * delPrime0 - delPrime0 * (1.0 / 3.0 + 134.0 * delPrime0 * delPrime0 / 81.0))
    delPrime = d1 / (adel * adel)
    no' = elNo el / (1.0 + delPrime)
    ao = (xke / no') ** x2o3
    sinio = sin (elInclo el)
    po = ao * omeosq
    con42 = 1.0 - 5.0 * cosio2
    con41 = -con42 - cosio2 - cosio2
    posq = po * po
    rp = ao * (1.0 - ecc)
    gsto' = case opsmode of
      Afspc ->
        let ts70 = epoch - 7305.0
            ds70 = fromIntegral (floor (ts70 + 1.0e-8) :: Int)
            tfrac = ts70 - ds70
            c1 = 1.72027916940703639e-2
            thgr70 = 1.7321343856509374
            fk5r = 5.07551419432269442e-15
            g = fmod (thgr70 + c1 * ds70 + (c1 + twoPi) * tfrac + ts70 * ts70 * fk5r) twoPi
         in if g < 0 then g + twoPi else g
      Improved -> gstime (epoch + 2433281.5)

    -- sgp4init proper
    ss = 78.0 / earthRadius + 1.0
    qzms2t = let q = (120.0 - 78.0) / earthRadius in q * q * q * q
    perige = (rp - 1.0) * earthRadius
    (sfour, qzms24)
      | perige < 156.0 =
          let s4 = if perige < 98.0 then 20.0 else perige - 78.0
              q = (120.0 - s4) / earthRadius
           in (s4 / earthRadius + 1.0, q * q * q * q)
      | otherwise = (ss, qzms2t)
    pinvsq = 1.0 / posq
    tsi = 1.0 / (ao - sfour)
    eta = ao * ecc * tsi
    etasq = eta * eta
    eeta = ecc * eta
    psisq = abs (1.0 - etasq)
    coef = qzms24 * tsi ** 4.0
    coef1 = coef / psisq ** 3.5
    cc2 =
      coef1 * no'
        * ( ao * (1.0 + 1.5 * etasq + eeta * (4.0 + etasq))
              + 0.375 * j2 * tsi / psisq * con41 * (8.0 + 3.0 * etasq * (8.0 + etasq))
          )
    cc1 = elBstar el * cc2
    cc3 = if ecc > 1.0e-4 then -2.0 * coef * tsi * j3oj2 * no' * sinio / ecc else 0
    x1mth2 = 1.0 - cosio2
    cc4 =
      2.0 * no' * coef1 * ao * omeosq
        * ( eta * (2.0 + 0.5 * etasq)
              + ecc * (0.5 + 2.0 * etasq)
              - j2 * tsi / (ao * psisq)
                * ( -3.0 * con41 * (1.0 - 2.0 * eeta + etasq * (1.5 - 0.5 * eeta))
                      + 0.75 * x1mth2 * (2.0 * etasq - eeta * (1.0 + etasq)) * cos (2.0 * elArgpo el)
                  )
          )
    cc5 = 2.0 * coef1 * ao * omeosq * (1.0 + 2.75 * (etasq + eeta) + eeta * etasq)
    cosio4 = cosio2 * cosio2
    temp1 = 1.5 * j2 * pinvsq * no'
    temp2 = 0.5 * temp1 * j2 * pinvsq
    temp3 = -0.46875 * j4 * pinvsq * pinvsq * no'
    mdot' =
      no'
        + 0.5 * temp1 * rteosq * con41
        + 0.0625 * temp2 * rteosq * (13.0 - 78.0 * cosio2 + 137.0 * cosio4)
    argpdot' =
      -0.5 * temp1 * con42
        + 0.0625 * temp2 * (7.0 - 114.0 * cosio2 + 395.0 * cosio4)
        + temp3 * (3.0 - 36.0 * cosio2 + 49.0 * cosio4)
    xhdot1 = -temp1 * cosio
    nodedot' = xhdot1 + (0.5 * temp2 * (4.0 - 19.0 * cosio2) + 2.0 * temp3 * (3.0 - 7.0 * cosio2)) * cosio
    delmotemp = 1.0 + eta * cos (elMo el)
    isDeep = twoPi / no' >= 225.0
    isimp0 = isDeep || rp < 220.0 / earthRadius + 1.0
    cc1sq = cc1 * cc1
    d2' = if isimp0 then 0 else 4.0 * ao * tsi * cc1sq
    tempd = d2' * tsi * cc1 / 3.0
    d3' = if isimp0 then 0 else (17.0 * ao + sfour) * tempd
    d4' = if isimp0 then 0 else 0.5 * tempd * ao * tsi * (221.0 * ao + 31.0 * sfour) * cc1
    t3cof' = if isimp0 then 0 else d2' + 2.0 * cc1sq
    t4cof' = if isimp0 then 0 else 0.25 * (3.0 * d3' + cc1 * (12.0 * d2' + 10.0 * cc1sq))
    t5cof' =
      if isimp0
        then 0
        else 0.2 * (3.0 * d4' + 12.0 * cc1 * d3' + 6.0 * d2' * d2' + 15.0 * cc1sq * (2.0 * d2' + cc1sq))

--------------------------------------------------------------------------------
-- Propagation

-- | Position (km) and velocity (km/s) in TEME, a given number of minutes
-- after the epoch. The result is written into the six arguments of the
-- continuation, so that nothing needs to be allocated for it.
-- Inlined, so that the continuations are known where it is called: otherwise
-- GHC calls them as unknown functions with six boxed Doubles, which made
-- propagation 1.4 times slower in WebAssembly and 1.2 times natively.
{-# INLINE sgp4 #-}
sgp4 :: Satrec -> Double -> (Sgp4Error -> r) -> (Double -> Double -> Double -> Double -> Double -> Double -> r) -> r
sgp4 s t failure success
  | nm0 <= 0.0 = failure MeanMotionBelowZero
  | em1 >= 1.0 || em1 < -0.001 = failure MeanEccentricityOutOfRange
  | isDeepSpace s && (ep < 0.0 || ep > 1.0) = failure PerturbedEccentricityOutOfRange
  | pl < 0.0 = failure SemiLatusRectumBelowZero
  | mrt < 1.0 = failure Decayed
  | otherwise =
      success
        (mrt * ux * earthRadius)
        (mrt * uy * earthRadius)
        (mrt * uz * earthRadius)
        ((mvt * ux + rvdot * vx) * vkmpersec)
        ((mvt * uy + rvdot * vy) * vkmpersec)
        ((mvt * uz + rvdot * vz) * vkmpersec)
  where
    xmdf = mo s + mdot s * t
    argpdf = argpo s + argpdot s * t
    nodedf = nodeo s + nodedot s * t
    t2 = t * t
    nodem0 = nodedf + nodecf s * t2
    (mm0, argpm0, tempa, tempe, templ)
      | isimp s = (xmdf, argpdf, 1.0 - cc1 s * t, bstar s * cc4 s * t, t2cof s * t2)
      | otherwise =
          let delomg = omgcof s * t
              delmtemp = 1.0 + eta s * cos xmdf
              delm = xmcof s * (delmtemp * delmtemp * delmtemp - delmo s)
              temp = delomg + delm
              mm' = xmdf + temp
              t3 = t2 * t
              t4 = t3 * t
           in ( mm'
              , argpdf - temp
              , 1.0 - cc1 s * t - d2 s * t2 - d3 s * t3 - d4 s * t4
              , bstar s * cc4 s * t + bstar s * cc5 s * (sin mm' - sinmao s)
              , t2cof s * t2 + t3cof s * t3 + t4 * (t4cof s + t * t5cof s)
              )
    -- Deep space: secular effects of the Sun and Moon, and resonance.
    (em0, argpm1, inclm, mm1, nodem1, nm0) = case deep s of
      Nothing -> (ecco s, argpm0, inclo s, mm0, nodem0, no s)
      Just d -> dspace s d t (ecco s) argpm0 (inclo s) mm0 nodem0 (no s)
    am = (xke / nm0) ** x2o3 * tempa * tempa
    nm = xke / am ** 1.5
    em1 = em0 - tempe
    em = if em1 < 1.0e-6 then 1.0e-6 else em1
    mm2 = mm1 + no s * templ
    xlm = fmod (mm2 + argpm1 + nodem1) twoPi
    nodem = fmod nodem1 twoPi
    argpm = fmod argpm1 twoPi
    mm = fmod (xlm - argpm - nodem) twoPi
    -- Deep space: periodic effects of the Sun and Moon.
    (ep, xincp, nodep, argpp, mp) = case deep s of
      Nothing -> (em, inclm, nodem, argpm, mm)
      Just d ->
        let (e', i', n', a', m') = dpper d (opsMode s) t em inclm nodem argpm mm
         in if i' < 0 then (e', -i', n' + pi, a' - pi, m') else (e', i', n', a', m')
    sinip = sin xincp
    cosip = cos xincp
    (aycof', xlcof', con41', x1mth2', x7thm1') = case deep s of
      Nothing -> (aycof s, xlcof s, con41 s, x1mth2 s, x7thm1 s)
      Just _ ->
        let cosisq = cosip * cosip
         in ( -0.5 * j3oj2 * sinip
            , if abs (cosip + 1.0) > 1.5e-12
                then -0.25 * j3oj2 * sinip * (3.0 + 5.0 * cosip) / (1.0 + cosip)
                else -0.25 * j3oj2 * sinip * (3.0 + 5.0 * cosip) / 1.5e-12
            , 3.0 * cosisq - 1.0
            , 1.0 - cosisq
            , 7.0 * cosisq - 1.0
            )

    -- Kepler's equation
    axnl = ep * cos argpp
    tempk = 1.0 / (am * (1.0 - ep * ep))
    aynl = ep * sin argpp + tempk * aycof'
    xl = mp + argpp + nodep + tempk * xlcof' * axnl
    u = fmod (xl - nodep) twoPi
    -- As in the reference, the sine and cosine kept are those of the last
    -- estimate before the final correction.
    (sineo1, coseo1) = kepler u (1 :: Int) 9999.9 0 0
    kepler eo1 ktr tem5 sn cs
      | abs tem5 >= 1.0e-12 && ktr <= 10 =
          let sn' = sin eo1
              cs' = cos eo1
              d = (u - aynl * cs' + axnl * sn' - eo1) / (1.0 - cs' * axnl - sn' * aynl)
              d' = if abs d >= 0.95 then (if d > 0 then 0.95 else -0.95) else d
           in kepler (eo1 + d') (ktr + 1) d' sn' cs'
      | otherwise = (sn, cs)
    ecose = axnl * coseo1 + aynl * sineo1
    esine = axnl * sineo1 - aynl * coseo1
    el2 = axnl * axnl + aynl * aynl
    pl = am * (1.0 - el2)
    rl = am * (1.0 - ecose)
    rdotl = sqrt am * esine / rl
    rvdotl = sqrt pl / rl
    betal = sqrt (1.0 - el2)
    tempb = esine / (1.0 + betal)
    sinu = am / rl * (sineo1 - aynl - axnl * tempb)
    cosu = am / rl * (coseo1 - axnl + aynl * tempb)
    su0 = catan2 sinu cosu
    sin2u = (cosu + cosu) * sinu
    cos2u = 1.0 - 2.0 * sinu * sinu
    tempp = 1.0 / pl
    temp1 = 0.5 * j2 * tempp
    temp2 = temp1 * tempp
    mrt = rl * (1.0 - 1.5 * temp2 * betal * con41') + 0.5 * temp1 * x1mth2' * cos2u
    su = su0 - 0.25 * temp2 * x7thm1' * sin2u
    xnode = nodep + 1.5 * temp2 * cosip * sin2u
    xinc = xincp + 1.5 * temp2 * cosip * sinip * cos2u
    mvt = rdotl - nm * temp1 * x1mth2' * sin2u / xke
    rvdot = rvdotl + nm * temp1 * (x1mth2' * cos2u + 1.5 * con41') / xke
    sinsu = sin su
    cossu = cos su
    snod = sin xnode
    cnod = cos xnode
    sini = sin xinc
    cosi = cos xinc
    xmx = -snod * cosi
    xmy = cnod * cosi
    ux = xmx * sinsu + cnod * cossu
    uy = xmy * sinsu + snod * cossu
    uz = sini * sinsu
    vx = xmx * cossu - cnod * sinsu
    vy = xmy * cossu - snod * sinsu
    vz = sini * cossu

--------------------------------------------------------------------------------
-- Deep space (SDP4): the Sun's and Moon's pull, and resonance with the
-- Earth's gravity field for orbits of about a day and half a day.

-- | What dscom works out: the periodic terms, and what dsinit needs.
data Dscom = Dscom
  { dsDeep :: Deep -- ^ with the resonance terms still zero
  , dsSinim, dsCosim, dsEmsq, dsEm, dsNm :: !Double
  , dsSolar, dsLunar :: !Terms
  }

-- | The terms computed once for the Sun (ss*, sz*) and once for the Moon (s*, z*).
data Terms = Terms
  { s1, s2, s3, s4, s5, s6, s7 :: !Double
  , z1, z2, z3, z11, z12, z13, z21, z22, z23, z31, z32, z33 :: !Double
  }

dscom :: Double -> Double -> Double -> Double -> Double -> Double -> Double -> Dscom
dscom epoch ep argpp tc inclp nodep np =
  Dscom
    { dsDeep =
        Deep
          { se2 = 2.0 * s1 solar * s6 solar
          , se3 = 2.0 * s1 solar * s7 solar
          , si2 = 2.0 * s2 solar * z12 solar
          , si3 = 2.0 * s2 solar * (z13 solar - z11 solar)
          , sl2 = -2.0 * s3 solar * z2 solar
          , sl3 = -2.0 * s3 solar * (z3 solar - z1 solar)
          , sl4 = -2.0 * s3 solar * (-21.0 - 9.0 * emsq) * zes
          , sgh2 = 2.0 * s4 solar * z32 solar
          , sgh3 = 2.0 * s4 solar * (z33 solar - z31 solar)
          , sgh4 = -18.0 * s4 solar * zes
          , sh2 = -2.0 * s2 solar * z22 solar
          , sh3 = -2.0 * s2 solar * (z23 solar - z21 solar)
          , ee2 = 2.0 * s1 lunar * s6 lunar
          , e3 = 2.0 * s1 lunar * s7 lunar
          , xi2 = 2.0 * s2 lunar * z12 lunar
          , xi3 = 2.0 * s2 lunar * (z13 lunar - z11 lunar)
          , xl2 = -2.0 * s3 lunar * z2 lunar
          , xl3 = -2.0 * s3 lunar * (z3 lunar - z1 lunar)
          , xl4 = -2.0 * s3 lunar * (-21.0 - 9.0 * emsq) * zel
          , xgh2 = 2.0 * s4 lunar * z32 lunar
          , xgh3 = 2.0 * s4 lunar * (z33 lunar - z31 lunar)
          , xgh4 = -18.0 * s4 lunar * zel
          , xh2 = -2.0 * s2 lunar * z22 lunar
          , xh3 = -2.0 * s2 lunar * (z23 lunar - z21 lunar)
          , zmol = fmod (4.7199672 + (0.2299715 * day - gam)) twoPi
          , zmos = fmod (6.2565837 + 0.017201977 * day) twoPi
          , irez = 0
          , d2201 = 0, d2211 = 0, d3210 = 0, d3222 = 0, d4410 = 0
          , d4422 = 0, d5220 = 0, d5232 = 0, d5421 = 0, d5433 = 0
          , dedt = 0, didt = 0, dmdt = 0, dnodt = 0, domdt = 0
          , del1 = 0, del2 = 0, del3 = 0, xfact = 0, xlamo = 0
          }
    , dsSinim = sinim
    , dsCosim = cosim
    , dsEmsq = emsq
    , dsEm = em
    , dsNm = nm
    , dsSolar = solar
    , dsLunar = lunar
    }
  where
    zes = 0.01675
    zel = 0.0549
    nm = np
    em = ep
    snodm = sin nodep
    cnodm = cos nodep
    sinomm = sin argpp
    cosomm = cos argpp
    sinim = sin inclp
    cosim = cos inclp
    emsq = em * em
    betasq = 1.0 - emsq
    rtemsq = sqrt betasq
    day = epoch + 18261.5 + tc / 1440.0
    xnodce = fmod (4.523602 - 9.2422029e-4 * day) twoPi
    stem = sin xnodce
    ctem = cos xnodce
    zcosil = 0.91375164 - 0.03568096 * ctem
    zsinil = sqrt (1.0 - zcosil * zcosil)
    zsinhl = 0.089683511 * stem / zsinil
    zcoshl = sqrt (1.0 - zsinhl * zsinhl)
    gam = 5.8351514 + 0.001944368 * day
    zx = catan2 (0.39785416 * stem / zsinil) (zcoshl * ctem + 0.91744867 * zsinhl * stem) + (gam - xnodce)
    xnoi = 1.0 / nm
    solar = terms 0.1945905 (-0.98088458) 0.91744867 0.39785416 cnodm snodm 2.9864797e-6
    lunar =
      terms (cos zx) (sin zx) zcosil zsinil
        (zcoshl * cnodm + zsinhl * snodm) (snodm * zcoshl - cnodm * zsinhl) 4.7968065e-7
    terms zcosg zsing zcosi zsini zcosh zsinh cc =
      Terms
        { s1 = -15.0 * em * s4'
        , s2 = -0.5 * s3' / rtemsq
        , s3 = s3'
        , s4 = s4'
        , s5 = x1 * x3 + x2 * x4
        , s6 = x2 * x3 + x1 * x4
        , s7 = x2 * x4 - x1 * x3
        , z1 = z1' + z1' + betasq * z31'
        , z2 = z2' + z2' + betasq * z32'
        , z3 = z3' + z3' + betasq * z33'
        , z11 = -6.0 * a1 * a5 + emsq * (-24.0 * x1 * x7 - 6.0 * x3 * x5)
        , z12 = -6.0 * (a1 * a6 + a3 * a5) + emsq * (-24.0 * (x2 * x7 + x1 * x8) + (-6.0) * (x3 * x6 + x4 * x5))
        , z13 = -6.0 * a3 * a6 + emsq * (-24.0 * x2 * x8 - 6.0 * x4 * x6)
        , z21 = 6.0 * a2 * a5 + emsq * (24.0 * x1 * x5 - 6.0 * x3 * x7)
        , z22 = 6.0 * (a4 * a5 + a2 * a6) + emsq * (24.0 * (x2 * x5 + x1 * x6) - 6.0 * (x4 * x7 + x3 * x8))
        , z23 = 6.0 * a4 * a6 + emsq * (24.0 * x2 * x6 - 6.0 * x4 * x8)
        , z31 = z31'
        , z32 = z32'
        , z33 = z33'
        }
      where
        a1 = zcosg * zcosh + zsing * zcosi * zsinh
        a3 = -zsing * zcosh + zcosg * zcosi * zsinh
        a7 = -zcosg * zsinh + zsing * zcosi * zcosh
        a8 = zsing * zsini
        a9 = zsing * zsinh + zcosg * zcosi * zcosh
        a10 = zcosg * zsini
        a2 = cosim * a7 + sinim * a8
        a4 = cosim * a9 + sinim * a10
        a5 = -sinim * a7 + cosim * a8
        a6 = -sinim * a9 + cosim * a10
        x1 = a1 * cosomm + a2 * sinomm
        x2 = a3 * cosomm + a4 * sinomm
        x3 = -a1 * sinomm + a2 * cosomm
        x4 = -a3 * sinomm + a4 * cosomm
        x5 = a5 * sinomm
        x6 = a6 * sinomm
        x7 = a5 * cosomm
        x8 = a6 * cosomm
        z31' = 12.0 * x1 * x1 - 3.0 * x3 * x3
        z32' = 24.0 * x1 * x2 - 6.0 * x3 * x4
        z33' = 12.0 * x2 * x2 - 3.0 * x4 * x4
        z1' = 3.0 * (a1 * a1 + a2 * a2) + z31' * emsq
        z2' = 6.0 * (a1 * a3 + a2 * a4) + z32' * emsq
        z3' = 3.0 * (a3 * a3 + a4 * a4) + z33' * emsq
        s3' = cc * xnoi
        s4' = s3' * rtemsq

-- | Earth's rotation rate, radians per minute.
rptim :: Double
rptim = 4.37526908801129966e-3

-- | Secular rates from the Sun and Moon, and the resonance terms.
dsinit ::
  Dscom -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> Deep
dsinit ds inclm gsto0 mo0 mdot0 no0 nodeo0 nodedot0 xpidot ecco0 eccsq argpo0 =
  (dsDeep ds)
    { irez = irez'
    , dedt = dedt'
    , didt = sis + s2 lunar * znl * (z11 lunar + z13 lunar)
    , dmdt = dmdt'
    , dnodt = dnodt'
    , domdt = domdt'
    , d2201 = res2 (\c -> temp22 * f220 * g201 c)
    , d2211 = res2 (\c -> temp22 * f221 * g211 c)
    , d3210 = res2 (\c -> temp32 * f321 * g310 c)
    , d3222 = res2 (\c -> temp32 * f322 * g322 c)
    , d4410 = res2 (\c -> temp44 * f441 * g410 c)
    , d4422 = res2 (\c -> temp44 * f442 * g422 c)
    , d5220 = res2 (\c -> temp52 * f522 * g520 c)
    , d5232 = res2 (\c -> temp52 * f523 * g532 c)
    , d5421 = res2 (\c -> temp54 * f542 * g521 c)
    , d5433 = res2 (\c -> temp54 * f543 * g533 c)
    , del1 = res1 (del1' * f311 * (1.0 + 2.0 * emsq) * q31 * aonv)
    , del2 = res1 (2.0 * del1' * f220r * g200 * q22)
    , del3 = res1 (3.0 * del1' * f330 * g300 * q33 * aonv)
    , xlamo = case irez' of
        2 -> fmod (mo0 + nodeo0 + nodeo0 - (theta + theta)) twoPi
        1 -> fmod (mo0 + nodeo0 + argpo0 - theta) twoPi
        _ -> 0
    , xfact = case irez' of
        2 -> mdot0 + dmdt' + 2.0 * (nodedot0 + dnodt' - rptim) - no0
        1 -> mdot0 + xpidot + dmdt' + domdt' + dnodt' - (no0 + rptim)
        _ -> 0
    }
  where
    solar = dsSolar ds
    lunar = dsLunar ds
    sinim = dsSinim ds
    cosim = dsCosim ds
    emsq = dsEmsq ds
    em = dsEm ds
    nm = dsNm ds
    q22 = 1.7891679e-6
    q31 = 2.1460748e-6
    q33 = 2.2123015e-7
    root22 = 1.7891679e-6
    root44 = 7.3636953e-9
    root54 = 2.1765803e-9
    root32 = 3.7393792e-7
    root52 = 1.1428639e-7
    znl = 1.5835218e-4
    zns = 1.19459e-5
    irez'
      | nm >= 8.26e-3 && nm <= 9.24e-3 && em >= 0.5 = 2
      | nm < 0.0052359877 && nm > 0.0034906585 = 1
      | otherwise = 0 :: Int
    ses = ss1 * zns * ss5
    sis = ss2 * zns * (sz11 + sz13)
    sls = -zns * ss3 * (sz1 + sz3 - 14.0 - 6.0 * emsq)
    sghs = ss4 * zns * (sz31 + sz33 - 6.0)
    equatorial = inclm < 5.2359877e-2 || inclm > pi - 5.2359877e-2
    shs0 = if equatorial then 0.0 else -zns * ss2 * (sz21 + sz23)
    shs = if sinim /= 0.0 then shs0 / sinim else shs0
    sgs = sghs - cosim * shs
    dedt' = ses + s1 lunar * znl * s5 lunar
    dmdt' = sls - znl * s3 lunar * (z1 lunar + z3 lunar - 14.0 - 6.0 * emsq)
    sghl = s4 lunar * znl * (z31 lunar + z33 lunar - 6.0)
    shll = if equatorial then 0.0 else -znl * s2 lunar * (z21 lunar + z23 lunar)
    (domdt', dnodt')
      | sinim /= 0.0 = (sgs + sghl - cosim / sinim * shll, shs + shll / sinim)
      | otherwise = (sgs + sghl, shs)
    theta = fmod gsto0 twoPi
    Terms {s1 = ss1, s2 = ss2, s3 = ss3, s4 = ss4, s5 = ss5, z1 = sz1, z3 = sz3, z11 = sz11, z13 = sz13, z21 = sz21, z23 = sz23, z31 = sz31, z33 = sz33} = solar
    aonv = (nm / xke) ** x2o3

    -- Half-day resonance (irez 2): uses the original eccentricity.
    res2 f = if irez' == 2 then f (g2coefs ecco0 eccsq) else 0
    cosisq = cosim * cosim
    sini2 = sinim * sinim
    f220 = 0.75 * (1.0 + 2.0 * cosim + cosisq)
    f221 = 1.5 * sini2
    f321 = 1.875 * sinim * (1.0 - 2.0 * cosim - 3.0 * cosisq)
    f322 = -1.875 * sinim * (1.0 + 2.0 * cosim - 3.0 * cosisq)
    f441 = 35.0 * sini2 * f220
    f442 = 39.375 * sini2 * sini2
    f522 = 9.84375 * sinim * (sini2 * (1.0 - 2.0 * cosim - 5.0 * cosisq) + 0.33333333 * (-2.0 + 4.0 * cosim + 6.0 * cosisq))
    f523 = sinim * (4.92187512 * sini2 * (-2.0 - 4.0 * cosim + 10.0 * cosisq) + 6.56250012 * (1.0 + 2.0 * cosim - 3.0 * cosisq))
    f542 = 29.53125 * sinim * (2.0 - 8.0 * cosim + cosisq * (-12.0 + 8.0 * cosim + 10.0 * cosisq))
    f543 = 29.53125 * sinim * (-2.0 - 8.0 * cosim + cosisq * (12.0 + 8.0 * cosim - 10.0 * cosisq))
    temp1a = 3.0 * (nm * nm) * (aonv * aonv)
    temp22 = temp1a * root22
    temp1b = temp1a * aonv
    temp32 = temp1b * root32
    temp1c = temp1b * aonv
    temp44 = 2.0 * temp1c * root44
    temp1d = temp1c * aonv
    temp52 = temp1d * root52
    temp54 = 2.0 * temp1d * root54

    -- One-day resonance (irez 1).
    res1 v = if irez' == 1 then v else 0
    g200 = 1.0 + emsq * (-2.5 + 0.8125 * emsq)
    g300 = 1.0 + emsq * (-6.0 + 6.60937 * emsq)
    f220r = 0.75 * (1.0 + cosim) * (1.0 + cosim)
    f311 = 0.9375 * sinim * sinim * (1.0 + 3.0 * cosim) - 0.75 * (1.0 + cosim)
    f330 = let c = 1.0 + cosim in 1.875 * c * c * c
    del1' = 3.0 * nm * nm * aonv * aonv

data G2 = G2 {g201, g211, g310, g322, g410, g422, g520, g521, g532, g533 :: !Double}

-- | Coefficients of the half-day resonance, fitted in eccentricity.
g2coefs :: Double -> Double -> G2
g2coefs em emsq =
  G2
    { g201 = -0.306 - (em - 0.64) * 0.44
    , g211 = if low then 3.616 - 13.247 * em + 16.29 * emsq else -72.099 + 331.819 * em - 508.738 * emsq + 266.724 * eoc
    , g310 = if low then -19.302 + 117.39 * em - 228.419 * emsq + 156.591 * eoc else -346.844 + 1582.851 * em - 2415.925 * emsq + 1246.113 * eoc
    , g322 = if low then -18.9068 + 109.7927 * em - 214.6334 * emsq + 146.5816 * eoc else -342.585 + 1554.908 * em - 2366.899 * emsq + 1215.972 * eoc
    , g410 = if low then -41.122 + 242.694 * em - 471.094 * emsq + 313.953 * eoc else -1052.797 + 4758.686 * em - 7193.992 * emsq + 3651.957 * eoc
    , g422 = if low then -146.407 + 841.88 * em - 1629.014 * emsq + 1083.435 * eoc else -3581.69 + 16178.11 * em - 24462.77 * emsq + 12422.52 * eoc
    , g520 =
        if low
          then -532.114 + 3017.977 * em - 5740.032 * emsq + 3708.276 * eoc
          else
            if em > 0.715
              then -5149.66 + 29936.92 * em - 54087.36 * emsq + 31324.56 * eoc
              else 1464.74 - 4664.75 * em + 3763.64 * emsq
    , g533 = if em < 0.7 then -919.2277 + 4988.61 * em - 9064.77 * emsq + 5542.21 * eoc else -37995.78 + 161616.52 * em - 229838.2 * emsq + 109377.94 * eoc
    , g521 = if em < 0.7 then -822.71072 + 4568.6173 * em - 8491.4146 * emsq + 5337.524 * eoc else -51752.104 + 218913.95 * em - 309468.16 * emsq + 146349.42 * eoc
    , g532 = if em < 0.7 then -853.666 + 4690.25 * em - 8624.77 * emsq + 5341.4 * eoc else -40023.88 + 170470.89 * em - 242699.48 * emsq + 115605.82 * eoc
    }
  where
    low = em <= 0.65
    eoc = em * emsq

-- | Secular changes and the resonance integration, from the epoch to t.
-- The reference keeps the integrator's state between calls to save work;
-- it always steps from the epoch in steps of 720 minutes, so starting from
-- the epoch every time gives the same numbers.
dspace :: Satrec -> Deep -> Double -> Double -> Double -> Double -> Double -> Double -> Double -> (Double, Double, Double, Double, Double, Double)
dspace s d t em argpm inclm mm nodem nm
  | irez d == 0 = (em', argpm', inclm', mm', nodem', nm)
  | otherwise = (em', argpm', inclm', mmRes, nodem', no s + (nmRes - no s))
  where
    theta = fmod (gsto s + t * rptim) twoPi
    em' = em + dedt d * t
    inclm' = inclm + didt d * t
    argpm' = argpm + domdt d * t
    nodem' = nodem + dnodt d * t
    mm' = mm + dmdt d * t
    delt = if t > 0.0 then 720.0 else -720.0
    (nmRes, xl) = integrate 0.0 (xlamo d) (no s)
    mmRes
      | irez d /= 1 = xl - 2.0 * nodem' + 2.0 * theta
      | otherwise = xl - nodem' - argpm' + theta
    integrate atime xli xni
      | abs (t - atime) >= 720.0 =
          integrate (atime + delt) (xli + (xldot * delt + xndt * 259200.0)) (xni + (xndt * delt + xnddt * 259200.0))
      | otherwise =
          let ft = t - atime
           in (xni + xndt * ft + xnddt * ft * ft * 0.5, xli + xldot * ft + xndt * ft * ft * 0.5)
      where
        (xndt, xldot, xnddt) = rates atime xli xni
    rates atime xli xni
      | irez d /= 2 =
          ( del1 d * sin (xli - fasx2) + del2 d * sin (2.0 * (xli - fasx4)) + del3 d * sin (3.0 * (xli - fasx6))
          , xni + xfact d
          , ( del1 d * cos (xli - fasx2)
                + 2.0 * del2 d * cos (2.0 * (xli - fasx4))
                + 3.0 * del3 d * cos (3.0 * (xli - fasx6))
            )
              * (xni + xfact d)
          )
      | otherwise =
          let xomi = argpo s + argpdot s * atime
              x2omi = xomi + xomi
              x2li = xli + xli
           in ( d2201 d * sin (x2omi + xli - g22)
                  + d2211 d * sin (xli - g22)
                  + d3210 d * sin (xomi + xli - g32)
                  + d3222 d * sin (-xomi + xli - g32)
                  + d4410 d * sin (x2omi + x2li - g44)
                  + d4422 d * sin (x2li - g44)
                  + d5220 d * sin (xomi + xli - g52)
                  + d5232 d * sin (-xomi + xli - g52)
                  + d5421 d * sin (xomi + x2li - g54)
                  + d5433 d * sin (-xomi + x2li - g54)
              , xni + xfact d
              , ( d2201 d * cos (x2omi + xli - g22)
                    + d2211 d * cos (xli - g22)
                    + d3210 d * cos (xomi + xli - g32)
                    + d3222 d * cos (-xomi + xli - g32)
                    + d5220 d * cos (xomi + xli - g52)
                    + d5232 d * cos (-xomi + xli - g52)
                    + 2.0
                      * ( d4410 d * cos (x2omi + x2li - g44)
                            + d4422 d * cos (x2li - g44)
                            + d5421 d * cos (xomi + x2li - g54)
                            + d5433 d * cos (-xomi + x2li - g54)
                        )
                )
                  * (xni + xfact d)
              )
    fasx2 = 0.13130908
    fasx4 = 2.8843198
    fasx6 = 0.37448087
    g22 = 5.7686396
    g32 = 0.95240898
    g44 = 1.8014998
    g52 = 1.050833
    g54 = 4.4108898

-- | Periodic effects of the Sun and Moon on the elements at time t.
dpper :: Deep -> OpsMode -> Double -> Double -> Double -> Double -> Double -> Double -> (Double, Double, Double, Double, Double)
dpper d opsmode t ep0 inclp0 nodep0 argpp0 mp0
  | inclp >= 0.2 =
      let ph' = ph / sinip
          pgh' = pgh - cosip * ph'
       in (ep, inclp, nodep0 + ph', argpp0 + pgh', mp0 + pl)
  | otherwise =
      -- Lyddane's modification, for low inclinations.
      let sinop = sin nodep0
          cosop = cos nodep0
          alfdp = sinip * sinop + (ph * cosop + pinc * cosip * sinop)
          betdp = sinip * cosop + (-ph * sinop + pinc * cosip * cosop)
          nodep1 = afspcWrap (fmod nodep0 twoPi)
          xls = mp0 + argpp0 + cosip * nodep1 + (pl + pgh - pinc * nodep1 * sinip)
          nodep2 = afspcWrap (catan2 alfdp betdp)
          nodep3
            | abs (nodep1 - nodep2) > pi = if nodep2 < nodep1 then nodep2 + twoPi else nodep2 - twoPi
            | otherwise = nodep2
          mp = mp0 + pl
       in (ep, inclp, nodep3, xls - mp - cosip * nodep3, mp)
  where
    zns = 1.19459e-5
    zes = 0.01675
    znl = 1.5835218e-4
    zel = 0.0549
    zmS = zmos d + zns * t
    zfS = zmS + 2.0 * zes * sin zmS
    sinzfS = sin zfS
    f2S = 0.5 * sinzfS * sinzfS - 0.25
    f3S = -0.5 * sinzfS * cos zfS
    zmL = zmol d + znl * t
    zfL = zmL + 2.0 * zel * sin zmL
    sinzfL = sin zfL
    f2L = 0.5 * sinzfL * sinzfL - 0.25
    f3L = -0.5 * sinzfL * cos zfL
    pe = (se2 d * f2S + se3 d * f3S) + (ee2 d * f2L + e3 d * f3L)
    pinc = (si2 d * f2S + si3 d * f3S) + (xi2 d * f2L + xi3 d * f3L)
    pl = (sl2 d * f2S + sl3 d * f3S + sl4 d * sinzfS) + (xl2 d * f2L + xl3 d * f3L + xl4 d * sinzfL)
    pgh = (sgh2 d * f2S + sgh3 d * f3S + sgh4 d * sinzfS) + (xgh2 d * f2L + xgh3 d * f3L + xgh4 d * sinzfL)
    ph = (sh2 d * f2S + sh3 d * f3S) + (xh2 d * f2L + xh3 d * f3L)
    inclp = inclp0 + pinc
    ep = ep0 + pe
    sinip = sin inclp
    cosip = cos inclp
    afspcWrap n = if n < 0.0 && opsmode == Afspc then n + twoPi else n
