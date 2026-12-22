-- | Satellites around a 3D globe. Orbital elements come from CelesTrak (a
-- snapshot served with the page, or live); Sgp4.hs works out where every
-- satellite is; WebGL2, called directly from Haskell, draws the Earth, the
-- satellites, and the orbit and ground track of the one you click.
--
-- Positions are computed for as many satellites as fit in a few
-- milliseconds per frame, taking turns. Each is stored with its velocity and
-- the time it was computed for, and the graphics card moves it on in a
-- straight line until its next turn; with thousands of satellites the line
-- is followed for a few frames at most.
{-# LANGUAGE BlockArguments #-}
{-# LANGUAGE RecordWildCards #-}

module Main (main) where

import Control.Monad (forM_, when)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.Word (Word8)
import Foreign.Marshal.Alloc (mallocBytes)
import Foreign.Ptr (Ptr)
import Foreign.Storable (peekElemOff, pokeElemOff)
import GHC.Arr (Array, listArray, unsafeAt)
import GHC.Float (double2Float)
import GHC.Wasm.Prim (JSString (..), JSVal, fromJSString, toJSString)
import Sgp4

--------------------------------------------------------------------------------
-- Vectors and 4 by 4 matrices (column-major, as WebGL expects)

data V3 = V3 !Double !Double !Double

add, sub :: V3 -> V3 -> V3
add (V3 a b c) (V3 x y z) = V3 (a + x) (b + y) (c + z)
sub (V3 a b c) (V3 x y z) = V3 (a - x) (b - y) (c - z)

scale :: Double -> V3 -> V3
scale k (V3 x y z) = V3 (k * x) (k * y) (k * z)

dot :: V3 -> V3 -> Double
dot (V3 a b c) (V3 x y z) = a * x + b * y + c * z

cross :: V3 -> V3 -> V3
cross (V3 a b c) (V3 x y z) = V3 (b * z - c * y) (c * x - a * z) (a * y - b * x)

norm :: V3 -> Double
norm v = sqrt (dot v v)

normalize :: V3 -> V3
normalize v = scale (1 / norm v) v

-- | Matrices are plain lists of 16 numbers: there are a few per frame, so
-- speed does not matter.
type M4 = [Double]

mul :: M4 -> M4 -> M4
mul a b = [sum [a !! (k * 4 + r) * b !! (c * 4 + k) | k <- [0 .. 3]] | c <- [0 .. 3], r <- [0 .. 3]]

lookAt :: V3 -> V3 -> V3 -> M4
lookAt eye centre up =
  [sx, ux, -fx, 0, sy, uy, -fy, 0, sz, uz, -fz, 0, -dot s eye, -dot u eye, dot f eye, 1]
  where
    f@(V3 fx fy fz) = normalize (sub centre eye)
    s@(V3 sx sy sz) = normalize (cross f up)
    u@(V3 ux uy uz) = cross s f

perspective :: Double -> Double -> Double -> Double -> M4
perspective fovy aspect near far =
  [t / aspect, 0, 0, 0, 0, t, 0, 0, 0, 0, (far + near) / (near - far), -1, 0, 0, 2 * far * near / (near - far), 0]
  where
    t = 1 / tan (fovy / 2)

-- | Turns about the z axis by minus the angle: from TEME, which keeps still
-- among the stars, to Earth-fixed coordinates, when the angle is the
-- Greenwich sidereal time.
unturn :: Double -> M4
unturn a = [c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] where c = cos a; s = sin a

unturnV :: Double -> V3 -> V3
unturnV a (V3 x y z) = V3 (c * x + s * y) (c * y - s * x) z where c = cos a; s = sin a

-- | Where a point ends up on the screen: x and y from -1 to 1, and w (behind
-- the camera when not positive).
project :: M4 -> V3 -> (Double, Double, Double)
project m (V3 x y z) = (cx / w, cy / w, w)
  where
    row r = m !! r * x + m !! (4 + r) * y + m !! (8 + r) * z + m !! (12 + r)
    cx = row 0
    cy = row 1
    w = row 3

--------------------------------------------------------------------------------
-- Time and the Earth

julianFromUnixMs :: Double -> Double
julianFromUnixMs ms = ms / 86400000 + 2440587.5

-- | Direction of the Sun in TEME, accurate to about 0.01° (the Astronomical
-- Almanac's low-precision formula), from a Julian date.
sunDirection :: Double -> V3
sunDirection jd = V3 (cos lambda) (cos eps * sin lambda) (sin eps * sin lambda)
  where
    n = jd - 2451545.0
    rad = pi / 180
    l = (280.460 + 0.9856474 * n) * rad
    g = (357.528 + 0.9856003 * n) * rad
    lambda = l + (1.915 * sin g + 0.020 * sin (2 * g)) * rad
    eps = (23.439 - 0.0000004 * n) * rad

-- | Latitude, longitude (degrees) and height (km) above the WGS-84
-- ellipsoid, of an Earth-fixed position.
geodetic :: V3 -> (Double, Double, Double)
geodetic (V3 x y z) = (lat / rad, atan2 y x / rad, height)
  where
    rad = pi / 180
    a = 6378.137
    f = 1 / 298.257223563
    e2 = f * (2 - f)
    r = sqrt (x * x + y * y)
    step phi = atan2 (z + a * e2 * sin phi / sqrt (1 - e2 * sin phi * sin phi)) r
    lat = iterate step (atan2 z r) !! 6
    c = a / sqrt (1 - e2 * sin lat * sin lat)
    height = if abs (cos lat) > 1e-9 then r / cos lat - c else abs z - c * (1 - e2)

--------------------------------------------------------------------------------
-- The browser

newtype GL = GL JSVal
newtype Program = Program JSVal
newtype Buffer = Buffer JSVal
newtype VertexArray = VertexArray JSVal
newtype Uniform = Uniform JSVal

str :: String -> JSVal
str s = case toJSString s of JSString v -> v

-- | A WebGL2 context on a canvas filling the page, kept at one pixel per
-- screen pixel.
foreign import javascript unsafe
  "const c = document.body.appendChild(document.createElement('canvas')); \
  \const gl = c.getContext('webgl2', { antialias: true }); \
  \const resize = () => { c.width = c.clientWidth * devicePixelRatio; c.height = c.clientHeight * devicePixelRatio; }; \
  \addEventListener('resize', resize); resize(); \
  \return gl;"
  newGL :: IO GL

-- | Compiles and links a vertex and a fragment shader.
foreign import javascript unsafe
  "const make = (type, source) => { \
  \  const s = $1.createShader(type); $1.shaderSource(s, source); $1.compileShader(s); \
  \  if (!$1.getShaderParameter(s, $1.COMPILE_STATUS)) throw new Error($1.getShaderInfoLog(s)); \
  \  return s; \
  \}; \
  \const p = $1.createProgram(); \
  \$1.attachShader(p, make($1.VERTEX_SHADER, $2)); \
  \$1.attachShader(p, make($1.FRAGMENT_SHADER, $3)); \
  \$1.linkProgram(p); \
  \if (!$1.getProgramParameter(p, $1.LINK_STATUS)) throw new Error($1.getProgramInfoLog(p)); \
  \return p;"
  makeProgram :: GL -> JSVal -> JSVal -> IO Program

foreign import javascript unsafe "$1.getUniformLocation($2, $3)"
  uniformLocation :: GL -> Program -> JSVal -> IO Uniform

foreign import javascript unsafe "$1.useProgram($2)" useProgram :: GL -> Program -> IO ()

foreign import javascript unsafe
  "$1.uniformMatrix4fv($2, false, new Float32Array(__exports.memory.buffer, $3, 16))"
  uniformMatrix :: GL -> Uniform -> Ptr Float -> IO ()

foreign import javascript unsafe "$1.uniform1f($2, $3)" uniform1 :: GL -> Uniform -> Double -> IO ()
foreign import javascript unsafe "$1.uniform3f($2, $3, $4, $5)" uniform3 :: GL -> Uniform -> Double -> Double -> Double -> IO ()
foreign import javascript unsafe "$1.uniform4f($2, $3, $4, $5, $6)" uniform4 :: GL -> Uniform -> Double -> Double -> Double -> Double -> IO ()

foreign import javascript unsafe "$1.createBuffer()" newBuffer :: GL -> IO Buffer
foreign import javascript unsafe "$1.createVertexArray()" newVertexArray :: GL -> IO VertexArray
foreign import javascript unsafe "$1.bindVertexArray($2)" bindVertexArray :: GL -> VertexArray -> IO ()

-- | Copies bytes from Haskell's memory into a GPU buffer, replacing it.
foreign import javascript unsafe
  "$1.bindBuffer($1.ARRAY_BUFFER, $2); \
  \$1.bufferData($1.ARRAY_BUFFER, new Uint8Array(__exports.memory.buffer, $3, $4), $1.DYNAMIC_DRAW);"
  bufferData :: GL -> Buffer -> Ptr a -> Int -> IO ()

-- | Feeds a vertex attribute from floats in a buffer: location, floats per
-- vertex, bytes from one vertex to the next, bytes before the first.
foreign import javascript unsafe
  "$1.bindBuffer($1.ARRAY_BUFFER, $2); \
  \$1.enableVertexAttribArray($3); \
  \$1.vertexAttribPointer($3, $4, $1.FLOAT, false, $5, $6);"
  attribute :: GL -> Buffer -> Int -> Int -> Int -> Int -> IO ()

-- | A texture from a picture; dark blue until the picture has loaded.
foreign import javascript unsafe
  "const t = $1.createTexture(); \
  \$1.bindTexture($1.TEXTURE_2D, t); \
  \$1.texImage2D($1.TEXTURE_2D, 0, $1.RGBA, 1, 1, 0, $1.RGBA, $1.UNSIGNED_BYTE, new Uint8Array([20, 40, 90, 255])); \
  \const img = new Image(); \
  \img.onload = () => { \
  \  $1.bindTexture($1.TEXTURE_2D, t); \
  \  $1.texImage2D($1.TEXTURE_2D, 0, $1.RGBA, $1.RGBA, $1.UNSIGNED_BYTE, img); \
  \  $1.generateMipmap($1.TEXTURE_2D); \
  \  $1.texParameteri($1.TEXTURE_2D, $1.TEXTURE_MIN_FILTER, $1.LINEAR_MIPMAP_LINEAR); \
  \}; \
  \img.src = $2; \
  \return t;"
  loadTexture :: GL -> JSVal -> IO JSVal

foreign import javascript unsafe "$1.bindTexture($1.TEXTURE_2D, $2)" bindTexture :: GL -> JSVal -> IO ()

foreign import javascript unsafe
  "$1.viewport(0, 0, $1.drawingBufferWidth, $1.drawingBufferHeight); \
  \$1.clearColor(0, 0, 0, 1); \
  \$1.enable($1.DEPTH_TEST); \
  \$1.clear($1.COLOR_BUFFER_BIT | $1.DEPTH_BUFFER_BIT);"
  clearScreen :: GL -> IO ()

-- | Draws vertices: mode (0 points, 3 line strip, 4 triangles), first, count.
foreign import javascript unsafe "$1.drawArrays($2, $3, $4)" drawArrays :: GL -> Int -> Int -> Int -> IO ()

points, lineStrip, triangles :: Int
points = 0
lineStrip = 3
triangles = 4

-- | Loads the elements (the page's JavaScript fetches and parses the JSON)
-- and returns how many satellites there are.
foreign import javascript safe "return await window.satellitePage.load();" loadElements :: IO Int

-- | Writes the numbers SGP4 needs, nine per satellite (see ommNumbers in
-- satellites-data.js).
foreign import javascript unsafe
  "window.satellitePage.fill(new Float64Array(__exports.memory.buffer, $1, $2));"
  fillElements :: Ptr Double -> Int -> IO ()

foreign import javascript unsafe "window.satellitePage.name($1)" satelliteNameJS :: Int -> IO JSVal

satelliteName :: Int -> IO String
satelliteName i = fromJSString . JSString <$> satelliteNameJS i

-- | Where the data came from and how old it is, for showing.
foreign import javascript unsafe "window.satellitePage.source()" dataSourceJS :: IO JSVal

-- | Everything that happened since the last frame, written as doubles:
-- 0, 1 drag in pixels; 2 wheel; 3, 4 click position (-1 if none) and
-- 5, 6 canvas size, in CSS pixels; 7 speed of time; 8 1 if "now" was
-- pressed; 9 milliseconds per frame for computing positions; 10 the time
-- now (milliseconds since 1970); 11 screen pixels per CSS pixel; 12 1 if
-- the night side is shaded.
foreign import javascript unsafe "window.satellitePage.poll(new Float64Array(__exports.memory.buffer, $1, 13))"
  pollInput :: Ptr Double -> IO ()

-- | Shows a text, with @TIME@ replaced by the given Julian date as UTC.
foreign import javascript unsafe
  "document.getElementById('info').textContent = \
  \$1.replace('@TIME@', new Date(($2 - 2440587.5) * 86400000).toISOString().slice(0, 19).replace('T', ' ') + ' UTC')"
  showInfo :: JSVal -> Double -> IO ()

foreign import javascript unsafe "performance.now()" now :: IO Double

foreign import javascript "wrapper sync"
  newFrameHandler :: (Double -> IO ()) -> IO JSVal

foreign import javascript unsafe
  "const loop = t => { $1(t); requestAnimationFrame(loop); }; requestAnimationFrame(loop);"
  animate :: JSVal -> IO ()

--------------------------------------------------------------------------------
-- Shaders

earthVertex, earthFragment, satelliteVertex, satelliteFragment, lineVertex, lineFragment :: String
earthVertex =
  "#version 300 es\n\
  \layout(location = 0) in vec3 position;\n\
  \layout(location = 1) in vec2 uv;\n\
  \uniform mat4 viewProjection;\n\
  \out vec3 normal; out vec2 texturePosition;\n\
  \void main() {\n\
  \  normal = normalize(position); texturePosition = uv;\n\
  \  gl_Position = viewProjection * vec4(position, 1.0);\n\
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
-- Each satellite: position (km) and velocity (km per minute) in TEME at a
-- time (minutes); it is moved on to the time "now" and turned to Earth-fixed
-- coordinates by the matrix.
satelliteVertex =
  "#version 300 es\n\
  \layout(location = 0) in vec3 position;\n\
  \layout(location = 1) in vec3 velocity;\n\
  \layout(location = 2) in float time;\n\
  \layout(location = 3) in vec3 tint;\n\
  \uniform mat4 temeToScreen; uniform float now; uniform float size; uniform vec4 highlight;\n\
  \out vec3 pointColour;\n\
  \void main() {\n\
  \  gl_Position = temeToScreen * vec4(position + velocity * (now - time), 1.0);\n\
  \  gl_PointSize = size;\n\
  \  pointColour = highlight.a > 0.0 ? highlight.rgb : tint;\n\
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

--------------------------------------------------------------------------------
-- Satellites

-- | What is known about the satellites, fixed after loading.
data Catalogue = Catalogue
  { count :: !Int
  , satrecs :: !(Array Int Satrec)
  , epochs :: !(Array Int Double) -- ^ Julian date of each satellite's elements
  , baseJd :: !Double -- ^ times on the graphics card are minutes after this
  }

-- | Floats per satellite in the buffer the graphics card reads: position,
-- velocity, time.
stride :: Int
stride = 7

-- | Colour by kind of orbit, from the period (minutes) and eccentricity.
orbitColour :: Double -> Double -> (Double, Double, Double)
orbitColour period ecc
  | ecc > 0.25 = (0.45, 0.85, 1.0) -- very elliptical (Molniya, transfer orbits)
  | period < 225 = (1.0, 0.82, 0.3) -- low Earth orbit
  | period < 1300 = (0.45, 1.0, 0.45) -- medium (navigation)
  | period < 1600 = (1.0, 0.45, 0.85) -- geosynchronous
  | otherwise = (0.7, 0.7, 0.7)

-- | Computes one satellite at a Julian date into its place in the buffer;
-- the error flag is 1 if SGP4 could not.
propagateInto :: Catalogue -> Ptr Float -> Ptr Word8 -> Double -> Int -> IO ()
propagateInto cat buffer errors jd i =
  sgp4 (satrecs cat `unsafeAt` i) ((jd - epochs cat `unsafeAt` i) * 1440) failure success
  where
    put k v = pokeElemOff buffer (stride * i + k) (double2Float v)
    tMinutes = (jd - baseJd cat) * 1440
    failure _ = do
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

-- | Position in TEME at a Julian date, if SGP4 can compute it.
positionAt :: Catalogue -> Int -> Double -> Maybe V3
positionAt cat i jd =
  sgp4 (satrecs cat `unsafeAt` i) ((jd - epochs cat `unsafeAt` i) * 1440) (const Nothing) \x y z _ _ _ -> Just (V3 x y z)

-- | Orbit and ground track of one satellite over one revolution from a
-- Julian date, as line strips. The orbit stays in TEME (the shader turns it
-- with the Earth's current angle); each point of the ground track is turned
-- by the angle at its own time and put on the surface.
trajectory :: Catalogue -> Int -> Double -> ([V3], [V3])
trajectory cat i jd = (map fst samples, map snd samples)
  where
    period = 2 * pi / meanMotion (satrecs cat `unsafeAt` i) / 1440 -- days
    steps = 256 :: Int
    samples =
      [ (p, scale (globeRadius * 1.003 / norm q) q)
      | k <- [0 .. steps]
      , let t = jd + period * fromIntegral k / fromIntegral steps
      , Just p <- [positionAt cat i t]
      , let q = unturnV (gstime t) p
      ]

writeV3s :: Ptr Float -> [V3] -> IO Int
writeV3s ptr vs = do
  forM_ (zip [0 ..] vs) \(k, V3 x y z) -> do
    pokeElemOff ptr (3 * k) (double2Float x)
    pokeElemOff ptr (3 * k + 1) (double2Float y)
    pokeElemOff ptr (3 * k + 2) (double2Float z)
  pure (length vs)

-- | The satellite drawn nearest to a point on the screen (within 12 CSS
-- pixels), not hidden by the Earth.
pick :: Catalogue -> Ptr Float -> Ptr Word8 -> M4 -> Double -> V3 -> Double -> (Double, Double) -> (Double, Double) -> IO (Maybe Int)
pick cat buffer errors temeToScreen gmst eye tNow (w, h) (cx, cy) = go 0 Nothing (12 * 12)
  where
    go i best bestD
      | i >= count cat = pure best
      | otherwise = do
          bad <- peekElemOff errors i
          p <- position i
          let (sx, sy, sw) = project temeToScreen p
              px = (sx + 1) / 2 * w
              py = (1 - sy) / 2 * h
              d = (px - cx) * (px - cx) + (py - cy) * (py - cy)
          if bad == 0 && sw > 0 && d < bestD && not (hidden (unturnV gmst p))
            then go (i + 1) (Just i) d
            else go (i + 1) best bestD
    position i = do
      [x, y, z, vx, vy, vz, t] <- mapM (\k -> realToFrac <$> peekElemOff buffer (stride * i + k)) [0 .. 6]
      pure (add (V3 x y z) (scale (tNow - t) (V3 vx vy vz)))
    -- Behind the Earth: the line from the eye to the point passes through it.
    hidden p =
      let d = sub p eye
          len = norm d
          dir = scale (1 / len) d
          b = dot eye dir
          c = dot eye eye - globeRadius * globeRadius
          disc = b * b - c
          t0 = -b - sqrt disc
       in disc > 0 && t0 > 0 && t0 < len

--------------------------------------------------------------------------------

data Camera = Camera {yaw, pitch, distance :: !Double}

-- | Simulated time: a Julian date at a moment of the page's clock, and how
-- fast it runs.
data Clock = Clock {anchorJd, anchorMs, speed :: !Double}

clockJd :: Clock -> Double -> Double
clockJd c ms = anchorJd c + (ms - anchorMs c) * speed c / 86400000

-- | What the user did since the last frame (see 'pollInput').
data Input = Input
  { dragX, dragY, wheel, clickX, clickY, cssWidth, cssHeight, newSpeed, resetNow, budgetMs, unixMs, pixelRatio, shadeNight :: !Double }

readInput :: Ptr Double -> IO Input
readInput p = do
  pollInput p
  let at = peekElemOff p
  Input <$> at 0 <*> at 1 <*> at 2 <*> at 3 <*> at 4 <*> at 5 <*> at 6 <*> at 7 <*> at 8 <*> at 9 <*> at 10 <*> at 11 <*> at 12

-- | Running sums for the timings shown, over 30 frames.
data Stats = Stats
  { frames :: !Int
  , sumInterval, sumCompute :: !Double
  , sumDone :: !Int
  , sumAll, lastFrameMs :: !Double
  }

-- | The orbit and ground track last computed: for which satellite, at what
-- time, how many points each, and how long it took.
data Lines = Lines {lineSat :: !Int, lineJd :: !Double, orbitCount, trackCount :: !Int, linesMs :: !Double}

-- | Everything set up once, and what changes from frame to frame.
data Scene = Scene
  { gl :: !GL
  , cat :: !Catalogue
  , source :: !String
  , initMs :: !Double
  , earthProgram, satelliteProgram, lineProgram :: !Program
  , uEarthMatrix, uSun, uNight, uSatMatrix, uNow, uSize, uHighlight, uLineMatrix, uLineColour :: !Uniform
  , picture :: !JSVal
  , earthArray, satelliteArray, orbitArray, trackArray :: !VertexArray
  , earthCorners :: !Int
  , satelliteBuffer, orbitBuffer, trackBuffer :: !Buffer
  , buffer :: !(Ptr Float) -- ^ satellites: position, velocity, time
  , errors :: !(Ptr Word8) -- ^ 1 for satellites SGP4 cannot compute
  , linePoints :: !(Ptr Float)
  , matrix :: !(Ptr Float)
  , input :: !(Ptr Double)
  , camera :: !(IORef Camera)
  , clock :: !(IORef Clock)
  , cursor :: !(IORef Int) -- ^ the next satellite to compute
  , selected :: !(IORef (Maybe (Int, String)))
  , lineCache :: !(IORef Lines)
  , stats :: !(IORef Stats)
  , shown :: !(IORef String)
  }

foreign export javascript "main"
  main :: IO ()

main :: IO ()
main = do
  gl <- newGL
  earthProgram <- makeProgram gl (str earthVertex) (str earthFragment)
  satelliteProgram <- makeProgram gl (str satelliteVertex) (str satelliteFragment)
  lineProgram <- makeProgram gl (str lineVertex) (str lineFragment)
  let uniform p name = uniformLocation gl p (str name)
  uEarthMatrix <- uniform earthProgram "viewProjection"
  uSun <- uniform earthProgram "sun"
  uNight <- uniform earthProgram "night"
  uSatMatrix <- uniform satelliteProgram "temeToScreen"
  uNow <- uniform satelliteProgram "now"
  uSize <- uniform satelliteProgram "size"
  uHighlight <- uniform satelliteProgram "highlight"
  uLineMatrix <- uniform lineProgram "matrix"
  uLineColour <- uniform lineProgram "lineColour"
  picture <- loadTexture gl (str "data/earth.jpg")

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
  input <- mallocBytes (13 * 8) :: IO (Ptr Double)
  start <- readInput input
  started <- now
  made <- mapM (readElements numbers) [0 .. n - 1]
  let startJd = julianFromUnixMs (unixMs start)
      cat =
        Catalogue
          { count = n
          , satrecs = listArray (0, n - 1) [sgp4init Improved el | (el, _) <- made]
          , epochs = listArray (0, n - 1) (map snd made)
          , baseJd = startJd
          }
  buffer <- mallocBytes (max 1 n * stride * 4) :: IO (Ptr Float)
  errors <- mallocBytes (max 1 n) :: IO (Ptr Word8)
  forM_ [0 .. n - 1] (propagateInto cat buffer errors startJd)
  initMs <- subtract started <$> now

  colours <- mallocBytes (max 1 n * 3 * 4) :: IO (Ptr Float)
  forM_ (zip [0 ..] made) \(i, (el, _)) -> do
    let period = 2 * pi / meanMotion (satrecs cat `unsafeAt` i)
        (r, g, b) = orbitColour period (elEcco el)
    pokeElemOff colours (3 * i) (double2Float r)
    pokeElemOff colours (3 * i + 1) (double2Float g)
    pokeElemOff colours (3 * i + 2) (double2Float b)
  satelliteArray <- newVertexArray gl
  bindVertexArray gl satelliteArray
  satelliteBuffer <- newBuffer gl
  bufferData gl satelliteBuffer buffer (n * stride * 4)
  attribute gl satelliteBuffer 0 3 (stride * 4) 0
  attribute gl satelliteBuffer 1 3 (stride * 4) 12
  attribute gl satelliteBuffer 2 1 (stride * 4) 24
  colourBuffer <- newBuffer gl
  bufferData gl colourBuffer colours (n * 3 * 4)
  attribute gl colourBuffer 3 3 12 0

  -- Orbit and ground track of the selected satellite
  linePoints <- mallocBytes (257 * 3 * 4) :: IO (Ptr Float)
  orbitArray <- newVertexArray gl
  bindVertexArray gl orbitArray
  orbitBuffer <- newBuffer gl
  attribute gl orbitBuffer 0 3 12 0
  trackArray <- newVertexArray gl
  bindVertexArray gl trackArray
  trackBuffer <- newBuffer gl
  attribute gl trackBuffer 0 3 12 0

  source <- fromJSString . JSString <$> dataSourceJS
  matrix <- mallocBytes (16 * 4) :: IO (Ptr Float)
  camera <- newIORef (Camera 0.3 0.5 26000)
  clock <- newIORef (Clock startJd (unixMs start) 1)
  cursor <- newIORef 0
  selected <- newIORef Nothing
  lineCache <- newIORef (Lines (-1) 0 0 0 0)
  stats <- newIORef (Stats 0 0 0 0 0 0)
  shown <- newIORef ""
  animate =<< newFrameHandler (frame Scene {..})

-- | The elements of satellite i, from the numbers the page wrote.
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
  Input {..} <- readInput input
  modifyIORef' camera \c ->
    Camera
      (yaw c - dragX * 0.005)
      (max (-1.5) (min 1.5 (pitch c + dragY * 0.005)))
      (max 8000 (min 400000 (distance c * exp (wheel * 0.001))))
  modifyIORef' clock \c ->
    if resetNow > 0
      then Clock (julianFromUnixMs unixMs) unixMs newSpeed
      else if newSpeed /= speed c then Clock (clockJd c unixMs) unixMs newSpeed else c
  jd <- (`clockJd` unixMs) <$> readIORef clock
  let n = count cat
      gmst = gstime jd
      tNow = (jd - baseJd cat) * 1440

  -- Positions, in turns, for at most budgetMs milliseconds.
  started <- now
  first <- readIORef cursor
  let go k
        | k >= n = pure k
        | otherwise = do
            propagateInto cat buffer errors jd ((first + k) `mod` n)
            if k `mod` 64 == 63
              then do t <- now; if t - started >= budgetMs then pure (k + 1) else go (k + 1)
              else go (k + 1)
  done <- go 0
  writeIORef cursor ((first + done) `mod` max 1 n)
  computed <- now

  Camera yw pt dist <- readIORef camera
  let eye = V3 (dist * cos pt * cos yw) (dist * cos pt * sin yw) (dist * sin pt)
      -- 45° across the narrower side, so that a phone held upright sees the
      -- whole Earth too.
      aspect = cssWidth / cssHeight
      fovy = if aspect >= 1 then pi / 4 else 2 * atan (tan (pi / 8) / aspect)
      viewProjection =
        perspective fovy aspect (dist * 0.05) (dist + 60000) `mul` lookAt eye (V3 0 0 0) (V3 0 0 1)
      temeToScreen = viewProjection `mul` unturn gmst
      setMatrix u m = do
        forM_ (zip [0 ..] m) \(k, v) -> pokeElemOff matrix k (double2Float v)
        uniformMatrix gl u matrix

  when (clickX >= 0) do
    hit <- pick cat buffer errors temeToScreen gmst eye tNow (cssWidth, cssHeight) (clickX, clickY)
    writeIORef selected =<< traverse (\i -> (,) i <$> satelliteName i) hit

  clearScreen gl
  useProgram gl earthProgram
  setMatrix uEarthMatrix viewProjection
  let V3 sx sy sz = unturnV gmst (sunDirection jd)
  uniform3 gl uSun sx sy sz
  -- the night side a fifth as bright, or as the day if the shade is off
  uniform1 gl uNight (if shadeNight > 0 then 0.22 else 1)
  bindTexture gl picture
  bindVertexArray gl earthArray
  drawArrays gl triangles 0 earthCorners

  useProgram gl satelliteProgram
  setMatrix uSatMatrix temeToScreen
  uniform1 gl uNow tNow
  bindVertexArray gl satelliteArray
  bufferData gl satelliteBuffer buffer (n * stride * 4)
  uniform1 gl uSize (2.5 * pixelRatio)
  uniform4 gl uHighlight 0 0 0 0
  drawArrays gl points 0 n

  sel <- readIORef selected
  selInfo <- case sel of
    Nothing -> pure ["click a satellite to see its orbit"]
    Just (i, name) -> do
      uniform1 gl uSize (7 * pixelRatio)
      uniform4 gl uHighlight 1 1 1 1
      drawArrays gl points i 1
      -- The lines are computed again when the satellite has gone 1/256 of
      -- the way round since they were last computed.
      let period = 2 * pi / meanMotion (satrecs cat `unsafeAt` i)
      old <- readIORef lineCache
      when (lineSat old /= i || abs (jd - lineJd old) * 1440 > period / 256) do
        t0 <- now
        let (orbit, track) = trajectory cat i jd
        orbitN <- writeV3s linePoints orbit
        bufferData gl orbitBuffer linePoints (orbitN * 12)
        trackN <- writeV3s linePoints track
        bufferData gl trackBuffer linePoints (trackN * 12)
        t1 <- now
        writeIORef lineCache (Lines i jd orbitN trackN (t1 - t0))
      Lines {..} <- readIORef lineCache
      useProgram gl lineProgram
      setMatrix uLineMatrix temeToScreen
      uniform4 gl uLineColour 0.4 0.8 1 1
      bindVertexArray gl orbitArray
      drawArrays gl lineStrip 0 orbitCount
      setMatrix uLineMatrix viewProjection
      uniform4 gl uLineColour 1 0.55 0.25 1
      bindVertexArray gl trackArray
      drawArrays gl lineStrip 0 trackCount
      pure (describe name period linesMs (unturnV gmst <$> positionAt cat i jd))
  finished <- now

  -- Averages over 30 frames.
  s <- readIORef stats
  let s' =
        Stats
          { frames = frames s + 1
          , sumInterval = sumInterval s + frameMs - lastFrameMs s
          , sumCompute = sumCompute s + computed - started
          , sumDone = sumDone s + done
          , sumAll = sumAll s + finished - started
          , lastFrameMs = frameMs
          }
  if frames s' == 30
    then do
      errorCount <- sum . map fromIntegral <$> mapM (peekElemOff errors) [0 .. n - 1]
      writeIORef shown (summary n errorCount source initMs s')
      writeIORef stats (Stats 0 0 0 0 0 frameMs)
    else writeIORef stats s'
  text <- readIORef shown
  showInfo (str ("@TIME@\n" ++ text ++ unlines selInfo)) jd

-- | The lines about all satellites and the timings.
summary :: Int -> Int -> String -> Double -> Stats -> String
summary n errorCount source initMs Stats {..} =
  unlines
    [ show n ++ " objects (" ++ show errorCount ++ " cannot be computed now)"
    , "data: " ++ source
    , "frame interval " ++ fixed 1 (sumInterval / f) ++ " ms"
    , "positions: " ++ fixed 0 perFrame ++ " per frame in " ++ fixed 2 (sumCompute / f) ++ " ms"
        ++ (if perFrame < fromIntegral n then " (all in " ++ fixed 1 (fromIntegral n / perFrame) ++ " frames)" else "")
    , "all Haskell work " ++ fixed 2 (sumAll / f) ++ " ms per frame"
    , "loading: " ++ fixed 0 initMs ++ " ms"
    ]
  where
    f = fromIntegral frames :: Double
    perFrame = fromIntegral sumDone / f

-- | The lines about the selected satellite, from its Earth-fixed position.
describe :: String -> Double -> Double -> Maybe V3 -> [String]
describe name _ _ Nothing = [name, "  cannot be computed at this time"]
describe name period linesMs (Just p) =
  [ name
  , "  height " ++ fixed 0 height ++ " km, period " ++ fixed 1 period ++ " min"
  , "  latitude " ++ fixed 2 lat ++ "°, longitude " ++ fixed 2 lon ++ "°"
  , "  orbit and track: 2 × 257 points in " ++ fixed 2 linesMs ++ " ms"
  ]
  where
    (lat, lon, height) = geodetic p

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
