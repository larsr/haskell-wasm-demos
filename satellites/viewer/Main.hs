-- | Satellites around the Earth, on a globe or on a flat map. Orbital
-- elements come from CelesTrak or Space-Track (a snapshot served with the
-- page) or live from CelesTrak; SGP4 (lib/space) works out where every
-- satellite is; WebGL2 (lib/browser) draws the Earth, the satellites, and
-- the orbit and ground track of the one you click.
--
-- Positions are computed for as many satellites as fit in a few
-- milliseconds per frame, taking turns. Each is stored with its velocity and
-- the time it was computed for, and the graphics card moves it on in a
-- straight line until its next turn; with thousands of satellites the line
-- is followed for a few frames at most.
{-# LANGUAGE BlockArguments #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RecordWildCards #-}

module Main (main) where

import Browser.Page (everyFrame, fromJS, jsString, now)
import Browser.WebGL
import Catalogue
import Drawn (movedOn)
import Control.Monad (forM_, when)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (intercalate, sortOn)
import Data.Word (Word8)
import Foreign.Marshal.Alloc (mallocBytes)
import Foreign.Ptr (Ptr)
import Foreign.Storable (peekElemOff, pokeElemOff)
import GHC.Arr (listArray, unsafeAt)
import GHC.Float (double2Float)
import GHC.Wasm.Prim (JSVal)
import Geometry.Frame (In (..), turn, turnMatrix)
import Geometry.Matrix
import Geometry.Vector
import Prelude hiding (lines)
import Quantity (inDegrees, inKilometres, kilometres)
import Space.Frame (EarthFixed, GroundPoint (..), Teme, earthTurn, overGround)
import Space.Sgp4 (Elements, OpsMode (..), fromOmm, sgp4init)
import Space.Sun (towardsSun)
import Time

--------------------------------------------------------------------------------
-- The page (see index.html)

-- | Loads the elements (the page's JavaScript fetches and parses the JSON)
-- and returns how many satellites there are.
foreign import javascript safe "return await window.satellitePage.load();" loadElements :: IO Int

-- | Writes the numbers SGP4 needs, nine per satellite (see ommNumbers in
-- satellites-data.js).
foreign import javascript unsafe
  "window.satellitePage.fill(new Float64Array(__exports.memory.buffer, $1, $2));"
  fillElements :: Ptr Double -> Int -> IO ()

-- | Writes the kind of each satellite (see kindCode in satellites-data.js).
foreign import javascript unsafe
  "window.satellitePage.kinds(new Uint8Array(__exports.memory.buffer, $1, $2));"
  fillKinds :: Ptr Word8 -> Int -> IO ()

foreign import javascript unsafe "window.satellitePage.name($1)" satelliteNameJS :: Int -> IO JSVal

satelliteName :: Satellite -> IO String
satelliteName (Satellite i) = fromJS <$> satelliteNameJS i

-- | Where the data came from and how old it is, for showing.
foreign import javascript unsafe "window.satellitePage.source()" dataSourceJS :: IO JSVal

-- | Everything that happened since the last frame, written as doubles:
-- 0, 1 drag in pixels; 2 wheel; 3, 4 click position (-1 if none) and
-- 5, 6 canvas size, in CSS pixels; 7 speed of time; 8 1 if "now" was
-- pressed; 9 milliseconds per frame for computing positions; 10 the time
-- now (milliseconds since 1970); 11 screen pixels per CSS pixel; 12 1 if
-- the night side is shaded; 13 1 for the flat map; 14 what the colours
-- show (see 'colourByFromCode'); 15 which satellites are shown (see
-- 'filterFromMask').
foreign import javascript unsafe "window.satellitePage.poll(new Float64Array(__exports.memory.buffer, $1, 16))"
  pollInput :: Ptr Double -> IO ()

-- | Shows the panel's text (see 'summary' for its form) and the time
-- (milliseconds since 1970).
foreign import javascript unsafe "window.satellitePage.info($1, $2)"
  showInfo :: JSVal -> Double -> IO ()

-- | Shows the key to the colours and the counts (as JSON, see 'keyJson').
foreign import javascript unsafe "window.satellitePage.key(JSON.parse($1))" showKey :: JSVal -> IO ()

--------------------------------------------------------------------------------
-- Shaders

earthVertex, earthFragment, satelliteVertex, satelliteFragment, lineVertex, lineFragment :: String
-- On the flat map each corner of the sphere goes to its longitude and
-- latitude (radians), from where it is in the picture.
earthVertex =
  "#version 300 es\n\
  \layout(location = 0) in vec3 position;\n\
  \layout(location = 1) in vec2 uv;\n\
  \uniform mat4 viewProjection; uniform float mapView;\n\
  \out vec3 normal; out vec2 texturePosition;\n\
  \void main() {\n\
  \  normal = normalize(position); texturePosition = uv;\n\
  \  vec4 p = mapView > 0.5 ? vec4(6.2831853 * uv.x - 3.1415927, 1.5707963 - 3.1415927 * uv.y, 0.0, 1.0) : vec4(position, 1.0);\n\
  \  gl_Position = viewProjection * p;\n\
  \}\n"
earthFragment =
  "#version 300 es\nprecision mediump float;\n\
  \in vec3 normal; in vec2 texturePosition;\n\
  \uniform sampler2D picture; uniform vec3 sun; uniform float night;\n\
  \out vec4 colour;\n\
  \void main() {\n\
  \  float day = smoothstep(-0.08, 0.08, dot(normalize(normal), sun));\n\
  \  colour = vec4(texture(picture, texturePosition).rgb * mix(night, 1.0, day), 1.0);\n\
  \}\n"
-- Each satellite: position (km) and velocity (km per minute) among the
-- stars (TEME) at a time (minutes); it is moved on to the time "now" along
-- its ellipse, as 'movedOn' (in Drawn.hs) does. On
-- the globe the matrix turns it with the Earth and projects it; on the map
-- it is turned with the Earth (temeToEarth) and put at its longitude and
-- latitude. A tint with alpha 0 hides it, and so does a position at the
-- centre of the Earth (where SGP4 failed).
satelliteVertex =
  "#version 300 es\n\
  \layout(location = 0) in vec3 position;\n\
  \layout(location = 1) in vec3 velocity;\n\
  \layout(location = 2) in float time;\n\
  \layout(location = 3) in vec4 tint;\n\
  \uniform mat4 temeToScreen; uniform mat4 temeToEarth; uniform float mapView;\n\
  \uniform float now; uniform float size; uniform vec4 highlight;\n\
  \out vec3 pointColour;\n\
  \vec3 movedOn(vec3 p, vec3 v, float dt) {\n\
  \  const float mu = 1434962880.0;\n\
  \  float r = length(p);\n\
  \  float a = 1.0 / (2.0 / max(r, 1.0) - dot(v, v) / mu);\n\
  \  if (r < 1.0 || a <= 0.0) return p + v * dt;\n\
  \  float n = sqrt(mu / (a * a * a));\n\
  \  float c0 = 1.0 - r / a, s0 = dot(p, v) / sqrt(mu * a);\n\
  \  float m = n * dt, e = m;\n\
  \  for (int k = 0; k < 12; k++) {\n\
  \    float f = e - c0 * sin(e) + s0 * (1.0 - cos(e)) - m;\n\
  \    float d = 1.0 - c0 * cos(e) + s0 * sin(e);\n\
  \    e -= clamp(f / d, -1.0, 1.0);\n\
  \  }\n\
  \  float h = sin(0.5 * e), e2 = e * e;\n\
  \  float eMinusSin = abs(e) < 0.2 ? e * e2 * (1.0 / 6.0 - e2 * (1.0 / 120.0 - e2 / 5040.0)) : e - sin(e);\n\
  \  return (1.0 - a / r * 2.0 * h * h) * p + (dt - eMinusSin / n) * v;\n\
  \}\n\
  \void main() {\n\
  \  vec3 p = movedOn(position, velocity, now - time);\n\
  \  gl_PointSize = size;\n\
  \  pointColour = highlight.a > 0.0 ? highlight.rgb : tint.rgb;\n\
  \  if (tint.a < 0.5 || dot(p, p) < 1.0) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); return; }\n\
  \  if (mapView > 0.5) {\n\
  \    vec3 e = (temeToEarth * vec4(p, 1.0)).xyz;\n\
  \    gl_Position = temeToScreen * vec4(atan(e.y, e.x), atan(e.z, length(e.xy)), -0.5, 1.0);\n\
  \  } else {\n\
  \    gl_Position = temeToScreen * vec4(p, 1.0);\n\
  \  }\n\
  \  // the highlight a little in front of the dot drawn at the same place\n\
  \  if (highlight.a > 0.0) gl_Position.z -= 0.001 * gl_Position.w;\n\
  \}\n"
satelliteFragment =
  "#version 300 es\nprecision mediump float;\n\
  \in vec3 pointColour; out vec4 colour;\n\
  \void main() {\n\
  \  if (length(gl_PointCoord - 0.5) > 0.5) discard;\n\
  \  colour = vec4(pointColour, 1.0);\n\
  \}\n"
lineVertex =
  "#version 300 es\n\
  \layout(location = 0) in vec3 position;\n\
  \uniform mat4 matrix;\n\
  \void main() { gl_Position = matrix * vec4(position, 1.0); }\n"
lineFragment =
  "#version 300 es\nprecision mediump float;\n\
  \uniform vec4 lineColour; out vec4 colour;\n\
  \void main() { colour = lineColour; }\n"

--------------------------------------------------------------------------------
-- The Earth

-- | Mean radius used for drawing, km.
globeRadius :: Double
globeRadius = 6371.0

-- | Triangles of a sphere with the picture's coordinates: 5 floats per
-- corner. Returns the number of corners.
writeSphere :: Ptr Float -> Int -> Int -> IO Int
writeSphere ptr slices stacks = do
  let corner i j =
        let u = fromIntegral i / fromIntegral slices
            v = fromIntegral j / fromIntegral stacks
            lon = 2 * pi * u - pi
            lat = pi / 2 - pi * v
         in [ globeRadius * cos lat * cos lon, globeRadius * cos lat * sin lon, globeRadius * sin lat, u, v ]
      values =
        concat
          [ concatMap (uncurry corner) [(i, j), (i + 1, j), (i + 1, j + 1), (i, j), (i + 1, j + 1), (i, j + 1)]
          | i <- [0 .. slices - 1]
          , j <- [0 .. stacks - 1]
          ]
  forM_ (zip [0 ..] values) \(k, v) -> pokeElemOff ptr k (double2Float v)
  pure (length values `div` 5)

-- | Longitude and latitude (radians, the latitude from the centre of the
-- Earth), as the flat map places things; the shader does the same.
onMap :: In EarthFixed -> (Double, Double)
onMap (In (V3 x y z)) = (atan2 y x, atan2 z (sqrt (x * x + y * y)))

--------------------------------------------------------------------------------
-- Satellites on the graphics card

-- | Floats per satellite in the buffer the graphics card reads: position,
-- velocity, time.
stride :: Int
stride = 7

-- | Computes one satellite at an instant into its place in the buffer; the
-- error flag is 1 if SGP4 could not.
propagateInto :: Catalogue -> Instant -> Ptr Float -> Ptr Word8 -> Instant -> Satellite -> IO ()
propagateInto cat start buffer errors t (Satellite i) =
  computed cat t (Satellite i) failure success
  where
    put k v = pokeElemOff buffer (stride * i + k) (double2Float v)
    tMinutes = inMinutes (between start t)
    failure = do
      forM_ [0 .. 5] \k -> put k 0 -- at the centre of the Earth: hidden
      put 6 tMinutes
      pokeElemOff errors i 1
    success x y z vx vy vz = do
      put 0 x
      put 1 y
      put 2 z
      put 3 (vx * 60)
      put 4 (vy * 60)
      put 5 (vz * 60)
      put 6 tMinutes
      pokeElemOff errors i 0

-- | Where the graphics card has a satellite now: its last computed
-- position moved on along its velocity.
drawnAt :: Ptr Float -> Double -> Satellite -> IO (In Teme)
drawnAt buffer tNow (Satellite i) = do
  [x, y, z, vx, vy, vz, t] <- mapM (\k -> realToFrac <$> peekElemOff buffer (stride * i + k)) [0 .. 6]
  pure (In (movedOn (V3 x y z) (V3 vx vy vz) (tNow - t)))

-- | How far the drawn positions are from SGP4's at an instant, over a
-- sample of the satellites shown: the middle distance, the one that 99% are
-- within, the largest (km), and the satellite with the largest.
drawnError :: Catalogue -> Ptr Float -> Ptr Word8 -> Ptr Float -> Instant -> Double -> IO (Maybe (Double, Double, Double, Int))
drawnError cat buffer errors colours t tNow = do
  let n = count cat
      sample = [ Satellite i | i <- [0, max 1 (n `div` 300) .. n - 1] ]
  ds <- fmap concat . mapM (\s@(Satellite i) -> do
          bad <- peekElemOff errors i
          visible <- (> 0) <$> peekElemOff colours (4 * i + 3)
          In drawn <- drawnAt buffer tNow s
          pure [ (norm (drawn ^-^ exact), i) | bad == 0, visible, Just (In exact) <- [positionAt cat t s] ]) $ sample
  let sorted = sortOn fst ds
      at q = fst (sorted !! min (length sorted - 1) (floor (q * fromIntegral (length sorted) :: Double)))
  pure (if null ds then Nothing else Just (at 0.5, at 0.99, fst (last sorted), snd (last sorted)))

-- | Colours (and whether shown, as alpha) of all satellites; counts the
-- satellites by kind, by freshness and by line of the key.
paint :: Catalogue -> Ptr Float -> ColourBy -> Filter -> Instant -> IO Counts
paint cat colours by shown t = do
  each <- mapM one (satellites cat)
  let tally f k = length (filter (== k) (map f each))
      keys = length (colourKey by)
  pure Counts
    { byKind = [ tally (\(kind, _, _, _) -> kind) k | k <- [minBound .. maxBound] ]
    , byFreshness = [ tally (\(_, fresh, _, _) -> fresh) f | f <- [minBound .. maxBound] ]
    , byKey = [ tally (\(_, _, key, visible) -> if visible then key else -1) k | k <- [0 .. keys - 1] ]
    , shownCount = tally (\(_, _, _, visible) -> visible) True
    }
  where
    one s@(Satellite i) = do
      let (key, (r, g, b)) = colourOf by cat t s
          visible = isShown shown cat t s
      pokeElemOff colours (4 * i) (double2Float r)
      pokeElemOff colours (4 * i + 1) (double2Float g)
      pokeElemOff colours (4 * i + 2) (double2Float b)
      pokeElemOff colours (4 * i + 3) (if visible then 1 else 0)
      pure (kinds cat `unsafeAt` i, freshness cat t s, key, visible)

-- | How many satellites there are of each kind and freshness (all of them),
-- and how many shown in each line of the key.
data Counts = Counts {byKind, byFreshness, byKey :: [Int], shownCount :: !Int}

-- | The key and the counts for the page:
-- {"key": [[name, "#rrggbb", count], ...], "kinds": [...], "ages": [...]}.
keyJson :: ColourBy -> Counts -> String
keyJson by Counts {..} =
  "{\"key\":[" ++ intercalate "," [ "[" ++ quote name ++ "," ++ quote (hex c) ++ "," ++ show n ++ "]" | ((name, c), n) <- zip (colourKey by) byKey ]
    ++ "],\"kinds\":" ++ show byKind ++ ",\"ages\":" ++ show byFreshness ++ ",\"shown\":" ++ show shownCount ++ "}"
  where
    quote s = "\"" ++ s ++ "\""
    hex (r, g, b) = '#' : concatMap byte [r, g, b]
    byte v = let k = max 0 (min 255 (round (v * 255))) :: Int in [digits !! (k `div` 16), digits !! (k `mod` 16)]
    digits = "0123456789abcdef"

--------------------------------------------------------------------------------
-- Looking at the Earth

-- | Two ways to look: a globe seen from a point in space, or a flat map
-- (longitude to the right, latitude up).
data View = Globe | FlatMap
  deriving (Eq)

-- | The globe's camera: around the Earth (radians) and how far (km); the
-- map's: the longitude and latitude in the middle (radians), and how much
-- it is enlarged.
data Camera = Camera {yaw, pitch, distance, mapLon, mapLat, mapZoom :: !Double}

-- | Simulated time: an instant at a moment of the page's clock, and how
-- fast it runs.
data Clock = Clock {anchor :: !Instant, anchorMs, speed :: !Double}

clockTime :: Clock -> Double -> Instant
clockTime c ms = later (seconds ((ms - anchorMs c) * speed c / 1000)) (anchor c)

-- | What the user did since the last frame (see 'pollInput').
data Input = Input
  { dragX, dragY, wheel, clickX, clickY, cssWidth, cssHeight, newSpeed, resetNow, budgetMs, unixMs, pixelRatio
  , shadeNight, flatMap, colourCode, showMask :: !Double }

readInput :: Ptr Double -> IO Input
readInput p = do
  pollInput p
  let at = peekElemOff p
  Input <$> at 0 <*> at 1 <*> at 2 <*> at 3 <*> at 4 <*> at 5 <*> at 6 <*> at 7 <*> at 8 <*> at 9 <*> at 10 <*> at 11
    <*> at 12 <*> at 13 <*> at 14 <*> at 15

-- | Map pixels (CSS) per radian, so that the whole map fits at zoom 1.
mapScale :: Camera -> (Double, Double) -> Double
mapScale cam (w, h) = mapZoom cam * min (w / (2 * pi)) (h / pi)

-- | Moves the camera as the user dragged and turned the wheel.
steer :: View -> (Double, Double) -> Input -> Camera -> Camera
steer view size Input {..} c = case view of
  Globe -> c
    { yaw = yaw c - dragX * 0.005
    , pitch = max (-1.5) (min 1.5 (pitch c + dragY * 0.005))
    , distance = max 8000 (min 400000 (distance c * exp (wheel * 0.001)))
    }
  FlatMap -> let k = mapScale c size in c
    { mapLon = max (-pi) (min pi (mapLon c - dragX / k))
    , mapLat = max (-pi / 2) (min (pi / 2) (mapLat c + dragY / k))
    , mapZoom = max 1 (min 30 (mapZoom c * exp (-wheel * 0.001)))
    }

-- | For the globe: where the eye is (km, Earth-fixed) and the matrix from
-- Earth-fixed coordinates to the screen. For the map: the matrix from
-- longitude and latitude to the screen.
globeMatrix :: Camera -> (Double, Double) -> (V3 Double, M4)
globeMatrix (Camera yw pt dist _ _ _) (w, h) = (eye, perspective fovy aspect (dist * 0.05) (dist + 60000) `mul` lookAt eye (V3 0 0 0) (V3 0 0 1))
  where
    eye = V3 (dist * cos pt * cos yw) (dist * cos pt * sin yw) (dist * sin pt)
    -- 45° across the narrower side, so that a phone held upright sees the
    -- whole Earth too
    aspect = w / h
    fovy = if aspect >= 1 then pi / 4 else 2 * atan (tan (pi / 8) / aspect)

mapMatrix :: Camera -> (Double, Double) -> M4
mapMatrix c size@(w, h) = orthographic (mapLon c - hw) (mapLon c + hw) (mapLat c - hh) (mapLat c + hh)
  where
    k = mapScale c size
    hw = w / 2 / k
    hh = h / 2 / k

-- | The satellite drawn nearest to a point on the screen (within 12 CSS
-- pixels), among those shown and, on the globe, not hidden by the Earth.
pick :: Catalogue -> Ptr Float -> Ptr Word8 -> Ptr Float -> (In Teme -> Maybe (Double, Double)) -> Double -> (Double, Double) -> (Double, Double) -> IO (Maybe Satellite)
pick cat buffer errors colours onScreen tNow (w, h) (cx, cy) = go (satellites cat) Nothing (12 * 12)
  where
    go [] best _ = pure best
    go (s@(Satellite i) : rest) best bestD = do
      bad <- peekElemOff errors i
      visible <- (> 0) <$> peekElemOff colours (4 * i + 3)
      p <- drawnAt buffer tNow s
      case onScreen p of
        Just (sx, sy) | bad == 0 && visible ->
          let px = (sx + 1) / 2 * w
              py = (1 - sy) / 2 * h
              d = (px - cx) * (px - cx) + (py - cy) * (py - cy)
           in if d < bestD then go rest (Just s) d else go rest best bestD
        _ -> go rest best bestD

-- | Behind the Earth, seen from the eye: the line from the eye to the point
-- passes through it.
hiddenFrom :: V3 Double -> In EarthFixed -> Bool
hiddenFrom eye (In p) = disc > 0 && t0 > 0 && t0 < len
  where
    d = p ^-^ eye
    len = norm d
    dir = (1 / len) *^ d
    b = dot eye dir
    c = dot eye eye - globeRadius * globeRadius
    disc = b * b - c
    t0 = -b - sqrt disc

--------------------------------------------------------------------------------

-- | Running sums for the timings shown, over 30 frames.
data Stats = Stats
  { frames :: !Int
  , sumInterval, sumCompute :: !Double
  , sumDone :: !Int
  , sumAll, lastFrameMs :: !Double
  }

-- | The orbit and ground track last computed: for which satellite, at what
-- time, in which view, how many points each, and how long it took.
data Lines = Lines {lineSat :: !Int, lineTime :: !Instant, lineView :: !View, orbitCount, trackCount :: !Int, linesMs :: !Double}

-- | Everything set up once, and what changes from frame to frame.
data Scene = Scene
  { gl :: !GL
  , cat :: !Catalogue
  , source :: !String
  , initMs :: !Double
  , earthProgram, satelliteProgram, lineProgram :: !Program
  , uEarthMatrix, uEarthFlat, uSun, uNight, uSatMatrix, uSatEarth, uSatFlat, uNow, uSize, uHighlight, uLineMatrix, uLineColour :: !Uniform
  , picture :: !Texture
  , earthArray, satelliteArray, orbitArray, trackArray :: !VertexArray
  , earthCorners :: !Int
  , satelliteBuffer, colourBuffer, orbitBuffer, trackBuffer :: !Buffer
  , buffer :: !(Ptr Float) -- ^ satellites: position, velocity, time
  , errors :: !(Ptr Word8) -- ^ 1 for satellites SGP4 cannot compute
  , colours :: !(Ptr Float) -- ^ satellites: colour, and 1 if shown
  , linePoints :: !(Ptr Float)
  , matrix :: !(Ptr Float)
  , input :: !(Ptr Double)
  , camera :: !(IORef Camera)
  , clock :: !(IORef Clock)
  , cursor :: !(IORef Int) -- ^ the next satellite to compute
  , timesFrom :: !(IORef Instant)
    -- ^ the times in the buffer are minutes since this instant, which is
    -- moved along with the clock: a Float has 24 bits, so minutes since
    -- the start of a long run would lose seconds
  , selected :: !(IORef (Maybe (Satellite, String)))
  , lineCache :: !(IORef Lines)
  , stats :: !(IORef Stats)
  , painted :: !(IORef (Double, Double, Counts)) -- ^ colour code and mask last painted with
  , shown :: !(IORef ([String], [String]))
  }

foreign export javascript "main"
  main :: IO ()

main :: IO ()
main = do
  gl <- newGL
  earthProgram <- makeProgram gl (jsString earthVertex) (jsString earthFragment)
  satelliteProgram <- makeProgram gl (jsString satelliteVertex) (jsString satelliteFragment)
  lineProgram <- makeProgram gl (jsString lineVertex) (jsString lineFragment)
  let uniform p name = uniformLocation gl p (jsString name)
  uEarthMatrix <- uniform earthProgram "viewProjection"
  uEarthFlat <- uniform earthProgram "mapView"
  uSun <- uniform earthProgram "sun"
  uNight <- uniform earthProgram "night"
  uSatMatrix <- uniform satelliteProgram "temeToScreen"
  uSatEarth <- uniform satelliteProgram "temeToEarth"
  uSatFlat <- uniform satelliteProgram "mapView"
  uNow <- uniform satelliteProgram "now"
  uSize <- uniform satelliteProgram "size"
  uHighlight <- uniform satelliteProgram "highlight"
  uLineMatrix <- uniform lineProgram "matrix"
  uLineColour <- uniform lineProgram "lineColour"
  picture <- loadTexture gl (jsString "data/earth.jpg")

  -- The Earth
  sphere <- mallocBytes (96 * 48 * 6 * 5 * 4) :: IO (Ptr Float)
  earthCorners <- writeSphere sphere 96 48
  earthArray <- newVertexArray gl
  bindVertexArray gl earthArray
  earthBuffer <- newBuffer gl
  bufferData gl earthBuffer sphere (earthCorners * 5 * 4)
  attribute gl earthBuffer 0 3 20 0
  attribute gl earthBuffer 1 2 20 12

  -- The satellites
  n <- loadElements
  numbers <- mallocBytes (max 1 n * 9 * 8) :: IO (Ptr Double)
  fillElements numbers (n * 9)
  kindCodes <- mallocBytes (max 1 n) :: IO (Ptr Word8)
  fillKinds kindCodes n
  kindList <- mapM (fmap (kindFromCode . fromIntegral) . peekElemOff kindCodes) [0 .. n - 1]
  input <- mallocBytes (16 * 8) :: IO (Ptr Double)
  start <- readInput input
  started <- now
  made <- mapM (readElements numbers) [0 .. n - 1]
  let startTime = fromUnixMilliseconds (unixMs start)
      cat =
        Catalogue
          { count = n
          , satrecs = listArray (0, n - 1) [sgp4init Improved el | (el, _) <- made]
          , elements = listArray (0, n - 1) (map fst made)
          , epochs = listArray (0, n - 1) [fromJulianDateUtc jd | (_, jd) <- made]
          , kinds = listArray (0, n - 1) kindList
          , base = startTime
          }
  buffer <- mallocBytes (max 1 n * stride * 4) :: IO (Ptr Float)
  errors <- mallocBytes (max 1 n) :: IO (Ptr Word8)
  forM_ (satellites cat) (propagateInto cat (base cat) buffer errors startTime)
  initMs <- subtract started <$> now

  colours <- mallocBytes (max 1 n * 4 * 4) :: IO (Ptr Float)
  let by = colourByFromCode (round (colourCode start))
  counts <- paint cat colours by (filterFromMask (round (showMask start))) startTime
  showKey (jsString (keyJson by counts))
  satelliteArray <- newVertexArray gl
  bindVertexArray gl satelliteArray
  satelliteBuffer <- newBuffer gl
  bufferData gl satelliteBuffer buffer (n * stride * 4)
  attribute gl satelliteBuffer 0 3 (stride * 4) 0
  attribute gl satelliteBuffer 1 3 (stride * 4) 12
  attribute gl satelliteBuffer 2 1 (stride * 4) 24
  colourBuffer <- newBuffer gl
  bufferData gl colourBuffer colours (n * 4 * 4)
  attribute gl colourBuffer 3 4 16 0

  -- Orbit and ground track of the selected satellite: room for the orbit
  -- (257 points) or the track on the map (256 separate pieces of line, of
  -- at most 4 points each, see mapPieces)
  linePoints <- mallocBytes (4 * 257 * 3 * 4) :: IO (Ptr Float)
  orbitArray <- newVertexArray gl
  bindVertexArray gl orbitArray
  orbitBuffer <- newBuffer gl
  attribute gl orbitBuffer 0 3 12 0
  trackArray <- newVertexArray gl
  bindVertexArray gl trackArray
  trackBuffer <- newBuffer gl
  attribute gl trackBuffer 0 3 12 0

  source <- fromJS <$> dataSourceJS
  matrix <- mallocBytes (16 * 4) :: IO (Ptr Float)
  camera <- newIORef (Camera 0.3 0.5 26000 0 0 1)
  clock <- newIORef (Clock startTime (unixMs start) 1)
  cursor <- newIORef 0
  timesFrom <- newIORef (base cat)
  selected <- newIORef Nothing
  lineCache <- newIORef (Lines (-1) startTime Globe 0 0 0)
  stats <- newIORef (Stats 0 0 0 0 0 0)
  painted <- newIORef (colourCode start, showMask start, counts)
  shown <- newIORef ([], [])
  everyFrame (frame Scene {..})

-- | The elements of satellite i, from the numbers the page wrote, and the
-- Julian date (UTC) of their epoch.
readElements :: Ptr Double -> Int -> IO (Elements, Double)
readElements numbers i = do
  let at k = peekElemOff numbers (9 * i + k)
  year <- at 0
  fromOmm (round year) <$> at 1 <*> at 2 <*> at 3 <*> at 4 <*> at 5 <*> at 6 <*> at 7 <*> at 8

-- | One frame: input, positions, drawing, text.
--
-- Not inlined: inlined into main, GHC 9.14 makes the program 7.4 MB
-- instead of 2.8 MB.
{-# NOINLINE frame #-}
frame :: Scene -> Double -> IO ()
frame Scene {..} frameMs = do
  inp@Input {..} <- readInput input
  let view = if flatMap > 0 then FlatMap else Globe
      size = (cssWidth, cssHeight)
  modifyIORef' camera (steer view size inp)
  modifyIORef' clock \c ->
    if resetNow > 0
      then Clock (fromUnixMilliseconds unixMs) unixMs newSpeed
      else if newSpeed /= speed c then Clock (clockTime c unixMs) unixMs newSpeed else c
  t <- (`clockTime` unixMs) <$> readIORef clock
  let n = count cat
      toEarth = earthTurn t

  -- Keep the times in the buffer small: when the clock is more than an
  -- hour from the instant they count from, count from a whole number of
  -- minutes nearer.
  from <- readIORef timesFrom
  let shift = fromIntegral (truncate (inMinutes (between from t)) :: Int) :: Double
  when (abs shift >= 60) do
    forM_ [0 .. n - 1] \i -> do
      old <- peekElemOff buffer (stride * i + 6)
      pokeElemOff buffer (stride * i + 6) (double2Float (realToFrac old - shift))
    writeIORef timesFrom (later (minutes shift) from)
  start <- readIORef timesFrom
  let tNow = inMinutes (between start t)

  -- Positions, in turns, for at most budgetMs milliseconds; all of them
  -- after a jump of the clock ("now"), as moving the old ones on over hours
  -- would put them far from their orbits.
  started <- now
  first <- readIORef cursor
  let budget = if resetNow > 0 then 1 / 0 else budgetMs
      go k
        | k >= n = pure k
        | otherwise = do
            propagateInto cat start buffer errors t (Satellite ((first + k) `mod` n))
            if k `mod` 64 == 63
              then do t' <- now; if t' - started >= budget then pure (k + 1) else go (k + 1)
              else go (k + 1)
  done <- go 0
  writeIORef cursor ((first + done) `mod` max 1 n)
  positionsDone <- now

  -- Colours, again when the choice changed and every 30 frames (as the
  -- elements age).
  s <- readIORef stats
  (oldCode, oldMask, _) <- readIORef painted
  when (oldCode /= colourCode || oldMask /= showMask || frames s == 29) do
    let by = colourByFromCode (round colourCode)
    counts <- paint cat colours by (filterFromMask (round showMask)) t
    bufferData gl colourBuffer colours (n * 4 * 4)
    writeIORef painted (colourCode, showMask, counts)
    -- a satellite the filters now hide is no longer selected
    readIORef selected >>= \case
      Just (Satellite i, _) -> do
        alpha <- peekElemOff colours (4 * i + 3)
        when (alpha < 0.5) (writeIORef selected Nothing)
      Nothing -> pure ()
    showKey (jsString (keyJson by counts))

  cam <- readIORef camera
  let (eye, earthToScreen) = globeMatrix cam size
      flatToScreen = mapMatrix cam size
      temeToScreen = earthToScreen `mul` turnMatrix toEarth
      onScreen p = case view of
        Globe ->
          let e = turn toEarth p
              (sx, sy, sw) = project earthToScreen (coordinates e)
           in if sw > 0 && not (hiddenFrom eye e) then Just (sx, sy) else Nothing
        FlatMap ->
          let (lon, lat) = onMap (turn toEarth p)
              (sx, sy, _) = project flatToScreen (V3 lon lat 0)
           in Just (sx, sy)
      setMatrix u m = do
        forM_ (zip [0 ..] m) \(k, v) -> pokeElemOff matrix k (double2Float v)
        uniformMatrix gl u matrix
      isFlat = if view == FlatMap then 1 else 0

  when (clickX >= 0) do
    hit <- pick cat buffer errors colours onScreen tNow size (clickX, clickY)
    writeIORef selected =<< traverse (\sat -> (,) sat <$> satelliteName sat) hit

  clearScreen gl
  useProgram gl earthProgram
  setMatrix uEarthMatrix (if view == FlatMap then flatToScreen else earthToScreen)
  uniform1 gl uEarthFlat isFlat
  let In (V3 sx sy sz) = towardsSun t
  uniform3 gl uSun sx sy sz
  -- the night side a fifth as bright, or as the day if the shade is off
  uniform1 gl uNight (if shadeNight > 0 then 0.22 else 1)
  bindTexture gl picture
  bindVertexArray gl earthArray
  drawArrays gl triangles 0 earthCorners

  useProgram gl satelliteProgram
  setMatrix uSatMatrix (if view == FlatMap then flatToScreen else temeToScreen)
  setMatrix uSatEarth (turnMatrix toEarth)
  uniform1 gl uSatFlat isFlat
  uniform1 gl uNow tNow
  bindVertexArray gl satelliteArray
  bufferData gl satelliteBuffer buffer (n * stride * 4)
  -- smaller on the whole map, where they crowd
  uniform1 gl uSize ((if view == FlatMap then min 2.5 (1.2 + 0.3 * mapZoom cam) else 2.5) * pixelRatio)
  uniform4 gl uHighlight 0 0 0 0
  drawArrays gl points 0 n

  sel <- readIORef selected
  selInfo <- case sel of
    Nothing -> pure (["click a satellite to see its orbit"], [])
    Just (sat@(Satellite i), name) -> do
      uniform1 gl uSize (7 * pixelRatio)
      uniform4 gl uHighlight 1 1 1 1
      drawArrays gl points i 1
      -- The lines are computed again when the satellite has gone 1/256 of
      -- the way round since they were last computed.
      let period = periodOf cat sat
      old <- readIORef lineCache
      when (lineSat old /= i || lineView old /= view || abs (inMinutes (between (lineTime old) t)) > inMinutes period / 256) do
        t0 <- now
        let (orbit, track) = trajectory cat (globeRadius * 1.003) t sat
        orbitN <- writeV3s linePoints (map coordinates orbit)
        bufferData gl orbitBuffer linePoints (orbitN * 12)
        trackN <- writeV3s linePoints case view of
          Globe -> map coordinates track
          FlatMap -> mapPieces (map onMap track)
        bufferData gl trackBuffer linePoints (trackN * 12)
        t1 <- now
        writeIORef lineCache (Lines i t view orbitN trackN (t1 - t0))
      Lines {..} <- readIORef lineCache
      useProgram gl lineProgram
      when (view == Globe) do
        setMatrix uLineMatrix temeToScreen
        uniform4 gl uLineColour 0.4 0.8 1 1
        bindVertexArray gl orbitArray
        drawArrays gl lineStrip 0 orbitCount
      setMatrix uLineMatrix (if view == FlatMap then flatToScreen else earthToScreen)
      uniform4 gl uLineColour 1 0.55 0.25 1
      bindVertexArray gl trackArray
      drawArrays gl (if view == FlatMap then lines else lineStrip) 0 trackCount
      pure ( describe name (kinds cat `unsafeAt` i) (between (epochs cat `unsafeAt` i) t) period
               (turn toEarth <$> positionAt cat t sat)
           , ["orbit and track\t2 × 257 points in " ++ fixed 2 linesMs ++ " ms"] )
  finished <- now

  -- Averages over 30 frames.
  let s' =
        Stats
          { frames = frames s + 1
          , sumInterval = sumInterval s + frameMs - lastFrameMs s
          , sumCompute = sumCompute s + positionsDone - started
          , sumDone = sumDone s + done
          , sumAll = sumAll s + finished - started
          , lastFrameMs = frameMs
          }
  if frames s' == 30
    then do
      errorCount <- sum . map fromIntegral <$> mapM (peekElemOff errors) [0 .. n - 1]
      (_, _, counts) <- readIORef painted
      off <- drawnError cat buffer errors colours t tNow
      offText <- traverse (\(middle, most, largest, worst) -> (,,,) middle most largest <$> satelliteName (Satellite worst)) off
      writeIORef shown (summary n (shownCount counts) errorCount source initMs offText s')
      writeIORef stats (Stats 0 0 0 0 0 frameMs)
    else writeIORef stats s'
  (overview, performance) <- readIORef shown
  let (pickedRows, pickedPerformance) = selInfo
  showInfo (jsString (unlines (overview ++ pickedRows ++ ["## performance"] ++ performance ++ pickedPerformance)))
    (toUnixMilliseconds t)

-- | The ground track on the map, as pieces of line between neighbouring
-- points (two points each), leaving out the pieces that would cross the
-- whole map where the track goes over longitude 180°.
mapPieces :: [(Double, Double)] -> [V3 Double]
mapPieces ps = concat (zipWith piece ps (drop 1 ps))
  where
    at lon lat = V3 lon lat (-0.4)
    piece (a, b) (c, d)
      -- over longitude 180°: two pieces, each to its edge of the map, with
      -- the latitude where the track crosses it
      | abs (c - a) > pi =
          let c' = if c < a then c + 2 * pi else c - 2 * pi
              edge = if c' > a then pi else -pi
              crossing = b + (d - b) * (edge - a) / (c' - a)
           in [at a b, at edge crossing, at (-edge) crossing, at c d]
      -- near a pole the longitude can change by much between two points;
      -- such a piece would be a stripe across the map, so it is left out
      | abs (c - a) > pi / 2 = []
      | otherwise = [at a b, at c d]

writeV3s :: Ptr Float -> [V3 Double] -> IO Int
writeV3s ptr vs = do
  forM_ (zip [0 ..] vs) \(k, V3 x y z) -> do
    pokeElemOff ptr (3 * k) (double2Float x)
    pokeElemOff ptr (3 * k + 1) (double2Float y)
    pokeElemOff ptr (3 * k + 2) (double2Float z)
  pure (length vs)

-- | The lines about all satellites and the timings.
summary :: Int -> Int -> Int -> String -> Double -> Maybe (Double, Double, Double, String) -> Stats -> ([String], [String])
summary n shownN errorCount source initMs off Stats {..} =
  ( [ grouped n ++ " objects · " ++ grouped shownN ++ " shown · " ++ grouped errorCount ++ " cannot be computed now"
    , "data\t" ++ source
    ]
  , [ "frame interval\t" ++ fixed 1 (sumInterval / f) ++ " ms"
    , "positions\t" ++ fixed 0 perFrame ++ " per frame in " ++ fixed 2 (sumCompute / f) ++ " ms"
        ++ (if perFrame < fromIntegral n then " (all in " ++ fixed 1 (fromIntegral n / perFrame) ++ " frames)" else "")
    , "Haskell work\t" ++ fixed 2 (sumAll / f) ++ " ms per frame"
    , case off of
        Just (offMiddle, off99, offMax, worstName) ->
          "drawn vs SGP4\t" ++ fixed 1 offMiddle ++ " km (middle), " ++ fixed 1 off99 ++ " km (99%), "
            ++ fixed 0 offMax ++ " km (largest, " ++ worstName ++ ")"
        Nothing -> "drawn vs SGP4\tno dots shown to compare"
    , "loading\t" ++ fixed 0 initMs ++ " ms"
    ]
  )
  where
    f = fromIntegral frames :: Double
    perFrame = fromIntegral sumDone / f

-- | The lines about the selected satellite: its name, kind, how old its
-- elements are, and where it is.
describe :: String -> Kind -> Duration -> Duration -> Maybe (In EarthFixed) -> [String]
describe name kind age period p =
  [ "# " ++ name
  , "kind\t" ++ kindName kind
  , "elements\t" ++ ageText age ++ " old"
  ]
    ++ case p of
      Nothing -> ["cannot be computed at this time"]
      Just q ->
        let place = overGround (kilometres 1) q
         in [ "height\t" ++ grouped (round (inKilometres (height place))) ++ " km"
            , "period\t" ++ fixed 1 (inMinutes period) ++ " min"
            , "latitude\t" ++ fixed 2 (inDegrees (latitude place)) ++ "°"
            , "longitude\t" ++ fixed 2 (inDegrees (longitude place)) ++ "°"
            ]

-- | A whole number with commas between thousands: "35,692".
grouped :: Int -> String
grouped k
  | k < 0 = '-' : grouped (negate k)
  | k < 1000 = show k
  | otherwise = grouped (k `div` 1000) ++ "," ++ drop 1 (show (1000 + k `mod` 1000))

-- | "5.2 hours", "3.1 days", "12 years".
ageText :: Duration -> String
ageText age
  | d < 1 = fixed 1 (d * 24) ++ " hours"
  | d < 365 = fixed 1 d ++ " days"
  | otherwise = fixed 0 (d / 365.25) ++ " years"
  where d = inDays age

-- | A number with a given count of decimals.
fixed :: Int -> Double -> String
fixed decimals v
  | decimals == 0 = show (round v :: Int)
  | otherwise = sign ++ show whole ++ "." ++ replicate (decimals - length digits) '0' ++ digits
  where
    k = 10 ^ decimals :: Int
    scaled = round (abs v * fromIntegral k) :: Int
    (whole, frac) = scaled `divMod` k
    digits = show frac
    sign = if v < 0 && scaled /= 0 then "-" else ""
