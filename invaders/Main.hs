-- | Lambda Invaders: a fixed shooter in the style of the 1978 arcade games,
-- with its own pixel art. A swarm marches back and forth and creeps down; shoot
-- it before it lands. The game itself is pure Haskell (step); only the input,
-- the drawing and the sound talk to the browser.
{-# LANGUAGE BlockArguments #-}

module Main (main) where

import Control.Monad (when)
import Data.Bits (testBit, (.&.))
import Data.Foldable (for_, traverse_)
import Data.Function ((&))
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (minimumBy)
import Data.Ord (comparing)
import Data.Set (Set)
import qualified Data.Set as Set
import GHC.Wasm.Prim (JSString (..), JSVal, toJSString)

--------------------------------------------------------------------------------
-- The world: 224 by 256 pixels, y pointing down, scaled up to fit the window.

worldW, worldH, playerY, groundY, ufoY :: Double
worldW = 224
worldH = 256
playerY = 216
groundY = 236
ufoY = 28

-- | x, y, width and height.
data Rect = Rect !Double !Double !Double !Double

bottom :: Rect -> Double
bottom (Rect _ y _ h) = y + h

overlaps :: Rect -> Rect -> Bool
overlaps (Rect x1 y1 w1 h1) (Rect x2 y2 w2 h2) =
  x1 < x2 + w2 && x2 < x1 + w1 && y1 < y2 + h2 && y2 < y1 + h1

--------------------------------------------------------------------------------
-- Pixel art. Each picture is kept as horizontal runs of lit pixels, so that
-- drawing a row of pixels costs one call to the browser.

data Sprite = Sprite
  { spriteW :: !Double
  , spriteRuns :: [(Double, Double, Double)] -- x, y, length
  }

sprite :: [String] -> Sprite
sprite rows =
  Sprite
    (fromIntegral (maximum (map length rows)))
    [ (fromIntegral x, fromIntegral y, fromIntegral n)
    | (y, row) <- zip [0 :: Int ..] rows
    , (x, n) <- runs 0 row
    ]
  where
    runs :: Int -> String -> [(Int, Int)]
    runs _ [] = []
    runs i s@(c : _)
      | c == 'X' = let (on, rest) = span (== 'X') s in (i, length on) : runs (i + length on) rest
      | otherwise = let (off, rest) = break (== 'X') s in runs (i + length off) rest

-- | Three kinds of alien, two animation frames each.
alienSprites :: [Sprite]
alienSprites =
  map
    sprite
    [ [ "..X..X.."
      , "...XX..."
      , "..XXXX.."
      , ".XX..XX."
      , "XXXXXXXX"
      , "X.XXXX.X"
      , "..X..X.."
      , ".X....X."
      ]
    , [ "..X..X.."
      , "...XX..."
      , "..XXXX.."
      , ".XX..XX."
      , "XXXXXXXX"
      , "X.XXXX.X"
      , ".X....X."
      , "..X..X.."
      ]
    , [ "...XXXXX..."
      , ".XXXXXXXXX."
      , "XX..XXX..XX"
      , "XXXXXXXXXXX"
      , "..XX...XX.."
      , ".X..XXX..X."
      , "X.........X"
      , "..........."
      ]
    , [ "...XXXXX..."
      , ".XXXXXXXXX."
      , "XX..XXX..XX"
      , "XXXXXXXXXXX"
      , "..XX...XX.."
      , ".X..XXX..X."
      , ".X.......X."
      , "..X.....X.."
      ]
    , [ "....XXXX...."
      , "..XXXXXXXX.."
      , ".XXXXXXXXXX."
      , "XXX..XX..XXX"
      , "XXXXXXXXXXXX"
      , "..XXX..XXX.."
      , ".XX..XX..XX."
      , "XX........XX"
      ]
    , [ "....XXXX...."
      , "..XXXXXXXX.."
      , ".XXXXXXXXXX."
      , "XXX..XX..XXX"
      , "XXXXXXXXXXXX"
      , "..XXX..XXX.."
      , ".XX..XX..XX."
      , "..XX....XX.."
      ]
    ]

alienSprite :: Int -> Int -> Sprite
alienSprite kind frame = alienSprites !! (kind * 2 + frame)

playerSprite, ufoSprite, alienBoomSprite, smallBoomSprite :: Sprite
playerSprite =
  sprite
    [ "......X......"
    , ".....XXX....."
    , "....XX.XX...."
    , "..XXXXXXXXX.."
    , ".XXXXXXXXXXX."
    , "XXXXXXXXXXXXX"
    , "XXX.XXXXX.XXX"
    , "XX.........XX"
    ]
ufoSprite =
  sprite
    [ ".....XXXXXX....."
    , "...XXXXXXXXXX..."
    , "..XXXXXXXXXXXX.."
    , ".XX.XX.XX.XX.XX."
    , "XXXXXXXXXXXXXXXX"
    , "..XXX..XX..XXX.."
    , "...X........X..."
    ]
alienBoomSprite =
  sprite
    [ "..X......X.."
    , "X..X.XX.X..X"
    , ".X..X..X..X."
    , "...X....X..."
    , "XX........XX"
    , "...X....X..."
    , ".X..X..X..X."
    , "X..X....X..X"
    ]
smallBoomSprite =
  sprite
    [ "X..X.X"
    , ".XXXX."
    , "XXXXXX"
    , ".XXXX."
    , "X.XX.X"
    , "..X..."
    ]

playerDeathSprites :: [Sprite]
playerDeathSprites =
  map
    sprite
    [ [ ".....X......."
      , "..X.....X...."
      , "....X.X..X..."
      , "X..XXXX.X...."
      , "..XXXXXXX..X."
      , ".XXXXXXXXXX.."
      , "XXXXXXXXXXXXX"
      ]
    , [ "X.....X....X."
      , "...X....X...."
      , ".X..XX.X..X.."
      , "...XXXX.X..X."
      , "X.XXXXXXX...."
      , ".XXXXXXXXXX.X"
      , "XXXXXXXXXXXXX"
      ]
    ]

bombSprites :: [Sprite]
bombSprites =
  map
    sprite
    [ [".X.", "X..", ".X.", "..X", ".X.", "X..", ".X."]
    , [".X.", "..X", ".X.", "X..", ".X.", "..X", ".X."]
    ]

-- | One shield, in cells of 2 by 2 pixels.
shieldShape :: [String]
shieldShape =
  [ "..XXXXXXX.."
  , ".XXXXXXXXX."
  , "XXXXXXXXXXX"
  , "XXXXXXXXXXX"
  , "XXXXXXXXXXX"
  , "XXX.....XXX"
  , "XX.......XX"
  , "XX.......XX"
  ]

-- | The top row of cells of the shields, and its y in pixels.
shieldRow :: Int
shieldRow = 92

shieldTop :: Double
shieldTop = 2 * fromIntegral shieldRow

-- | The cells of four shields, numbered in cells (pixel / 2).
initialShields :: Set (Int, Int)
initialShields =
  Set.fromList
    [ (left + x, shieldRow + y)
    | left <- [9, 37, 65, 93]
    , (y, row) <- zip [0 ..] shieldShape
    , (x, 'X') <- zip [0 ..] row
    ]

cellAt :: Double -> Double -> (Int, Int)
cellAt x y = (floor (x / 2), floor (y / 2))

cellRect :: (Int, Int) -> Rect
cellRect (cx, cy) = Rect (2 * fromIntegral cx) (2 * fromIntegral cy) 2 2

--------------------------------------------------------------------------------
-- The game state

data Phase
  = Title
  | Playing
  | Dying !Double -- ^ seconds since the player was hit
  | WaveClear !Double
  | GameOver !Double

data BoomKind = AlienBoom !Int | SmallBoom | UfoScore !Int

-- | An explosion: where, how many seconds old, and what blew up.
data Boom = Boom !Double !Double !Double !BoomKind

-- | The shapes of sound wave the browser can make, in the order beep expects.
data Wave = Square | Sawtooth | Triangle
  deriving (Enum)

-- | Start frequency, end frequency, seconds, wave.
data Sound = Sound !Double !Double !Double !Wave

data Game = Game
  { gPhase :: !Phase
  , gPlayerX :: !Double -- ^ centre of the cannon
  , gShot :: !(Maybe (Double, Double))
  , gAliens :: !(Set (Int, Int)) -- ^ (column, row) of the living aliens
  , gSwarmX :: !Double
  , gSwarmY :: !Double
  , gDir :: !Double -- ^ 1 right, -1 left
  , gStepTimer :: !Double
  , gBeat :: !Int -- ^ counts the swarm's steps, 0 to 3
  , gBombs :: ![(Double, Double)]
  , gBombTimer :: !Double
  , gShields :: !(Set (Int, Int))
  , gUfo :: !(Maybe (Double, Double)) -- ^ x and velocity
  , gUfoTimer :: !Double
  , gBooms :: ![Boom]
  , gScore :: !Int
  , gHiScore :: !Int
  , gLives :: !Int
  , gWave :: !Int
  , gSeed :: !Int
  , gSounds :: ![Sound] -- ^ to be played after this frame, newest first
  }

-- | Everything that happens in the game is a change to its state.
type Update = Game -> Game

data Input = Input
  { inLeft :: !Bool
  , inRight :: !Bool
  , inFire :: !Bool
  , inStart :: !Bool -- ^ start was pressed since the last frame
  }

-- | A new game, with the first wave waiting.
newGame :: Phase -> Int -> Int -> Game
newGame phase hi seed =
  startWave
    1
    Game
      { gPhase = phase
      , gBeat = 0
      , gBooms = []
      , gScore = 0
      , gHiScore = hi
      , gLives = 3
      , gSeed = seed
      , gSounds = []
      , -- startWave sets the rest.
        gWave = 0
      , gPlayerX = 0
      , gShot = Nothing
      , gAliens = Set.empty
      , gSwarmX = 0
      , gSwarmY = 0
      , gDir = 0
      , gStepTimer = 0
      , gBombs = []
      , gBombTimer = 0
      , gShields = Set.empty
      , gUfo = Nothing
      , gUfoTimer = 0
      }

-- | A fresh swarm, which starts lower in later waves.
startWave :: Int -> Update
startWave n g =
  g
    { gWave = n
    , gAliens = Set.fromList [(c, r) | c <- [0 .. 10], r <- [0 .. 4]]
    , gSwarmX = 24
    , gSwarmY = 56 + 8 * fromIntegral (min 4 (n - 1))
    , gDir = 1
    , gStepTimer = 0.5
    , gShot = Nothing
    , gBombs = []
    , gBombTimer = 1.5
    , gShields = initialShields
    , gUfo = Nothing
    , gUfoTimer = 15
    , gPlayerX = 112
    }

isPlaying :: Game -> Bool
isPlaying g = case gPhase g of
  Playing -> True
  _ -> False

--------------------------------------------------------------------------------
-- Where things are

-- | The kind of alien in each row: one row of 0, two of 1, two of 2.
rowKind :: Int -> Int
rowKind r
  | r == 0 = 0
  | r <= 2 = 1
  | otherwise = 2

kindPoints :: Int -> Int
kindPoints k = [30, 20, 10] !! k

-- | The left edge of a column of the swarm. Each alien sits centred in a cell
-- of 16 by 16 pixels.
columnX :: Game -> Int -> Double
columnX g c = gSwarmX g + fromIntegral c * 16

alienRect :: Game -> (Int, Int) -> Rect
alienRect g (c, r) = Rect (columnX g c + (16 - w) / 2) (gSwarmY g + fromIntegral r * 16) w 8
  where
    w = spriteW (alienSprite (rowKind r) 0)

-- | Which of the two pictures of each alien to show.
alienFrame :: Game -> Int
alienFrame g = gBeat g `mod` 2

playerRect :: Game -> Rect
playerRect g = Rect (gPlayerX g - 6) playerY 13 8

bombRect :: (Double, Double) -> Rect
bombRect (x, y) = Rect (x - 1) y 3 7

ufoRect :: Double -> Rect
ufoRect x = Rect x ufoY 16 7

--------------------------------------------------------------------------------
-- Small pieces of the rules

-- | Hands a number from 0 up to 1 to an update. The numbers come from a linear
-- congruential generator. Int has 32 bits in WebAssembly, so the arithmetic
-- wraps; the mask keeps the low 31 bits.
withRandom :: (Double -> Update) -> Update
withRandom f g = f (fromIntegral s / 2 ^ (31 :: Int)) g {gSeed = s}
  where
    s = (gSeed g * 1103515245 + 12345) .&. 0x7fffffff

-- | Picks from a list with a number from 0 up to 1.
pick :: Double -> [a] -> a
pick p xs = xs !! min (n - 1) (floor (p * fromIntegral n))
  where
    n = length xs

play :: Double -> Double -> Double -> Wave -> Update
play from to seconds wave g = g {gSounds = Sound from to seconds wave : gSounds g}

boom :: Double -> Double -> BoomKind -> Update
boom x y kind g = g {gBooms = Boom x y 0 kind : gBooms g}

addScore :: Int -> Update
addScore n g = g {gScore = s, gHiScore = max (gHiScore g) s}
  where
    s = gScore g + n

-- | Knocks a ragged hole in a shield around a cell: the cell itself and about
-- half of its neighbours.
chip :: (Int, Int) -> Update
chip (cx, cy) g0 = foldl' bite g0 [(dx, dy) | dx <- [-1, 0, 1], dy <- [-1, 0, 1]]
  where
    bite g (dx, dy) = withRandom (\p -> if (dx, dy) == (0, 0) || p < 0.5 then remove else id) g
      where
        remove h = h {gShields = Set.delete (cx + dx, cy + dy) (gShields h)}

killPlayer :: Update
killPlayer g =
  play 400 40 1.2 Sawtooth g {gPhase = Dying 0, gLives = gLives g - 1, gShot = Nothing}

--------------------------------------------------------------------------------
-- One step of the game. It is pure: the same input and state give the same
-- result, and the browser only sees the result.

-- | Steps of a fixed length, so that fast things do not jump past what they hit.
tick :: Double
tick = 1 / 120

advance :: Input -> Double -> Update
advance input t g
  | t <= 0 = g
  | otherwise = advance input {inStart = False} (t - tick) (step input (min tick t) g)

step :: Input -> Double -> Update
step input h g = case gPhase g of
  Title
    | inStart input -> restart
    | otherwise -> g
  GameOver t
    | t > 1 && inStart input -> restart
    | otherwise -> wait (GameOver (t + h))
  Dying t
    | t + h < 1.5 -> wait (Dying (t + h))
    | gLives g <= 0 -> g {gPhase = GameOver 0}
    | otherwise -> g {gPhase = Playing, gBombs = [], gShot = Nothing, gPlayerX = 112}
  WaveClear t
    | t + h < 2 -> wait (WaveClear (t + h))
    | otherwise -> (startWave (gWave g + 1) g) {gPhase = Playing}
  Playing ->
    g
      & march h
      & movePlayer input h
      & fire input
      & moveShot h
      & moveBombs h
      & dropBombs h
      & moveUfo h
      & ageBooms h
      & checkCleared
  where
    restart = newGame Playing (gHiScore g) (gSeed g)
    -- Between rounds only the explosions move on.
    wait phase = (ageBooms h g) {gPhase = phase}

movePlayer :: Input -> Double -> Update
movePlayer input h g = g {gPlayerX = max 10 (min (worldW - 10) (gPlayerX g + dx))}
  where
    dx = 80 * h * (key inRight - key inLeft)
    key f = if f input then 1 else 0

-- | Only one shot can be in the air at a time.
fire :: Input -> Update
fire input g = case gShot g of
  Nothing | inFire input -> play 1400 300 0.12 Triangle g {gShot = Just (gPlayerX g, playerY - 4)}
  _ -> g

-- | The shot flies up until it hits something: an alien, the UFO, a bomb, a
-- shield, or the top of the screen.
moveShot :: Double -> Update
moveShot h g = case gShot g of
  Nothing -> g
  Just (x, y0)
    | y < 20 -> gone & boom x 20 SmallBoom
    | (a@(_, row) : _) <- filter (overlaps shot . alienRect g) (Set.toList (gAliens g)) ->
        let Rect ax ay aw _ = alienRect g a
            kind = rowKind row
         in gone {gAliens = Set.delete a (gAliens g)}
              & boom (ax + aw / 2) ay (AlienBoom kind)
              & addScore (kindPoints kind)
              & play 300 60 0.2 Sawtooth
    | Just (ux, _) <- gUfo g
    , overlaps shot (ufoRect ux) ->
        gone {gUfo = Nothing} & withRandom \p g' ->
          let points = pick p [50, 100, 150, 300]
           in g'
                & boom (ux + 8) ufoY (UfoScore points)
                & addScore points
                & play 900 100 0.5 Sawtooth
    | (before, _ : after) <- break (overlaps shot . bombRect) (gBombs g) ->
        gone {gBombs = before ++ after} & boom x y SmallBoom
    | (cell : _) <- filter (`Set.member` gShields g) [cellAt x y, cellAt x (y + 2)] ->
        gone & chip cell
    | otherwise -> g {gShot = Just (x, y)}
    where
      y = y0 - 240 * h
      shot = Rect x y 1 4
  where
    gone = g {gShot = Nothing}

-- | Bombs fall until they hit the ground, the player or a shield.
moveBombs :: Double -> Update
moveBombs h g0 = foldl' move g0 {gBombs = []} (gBombs g0)
  where
    speed = 70 + 5 * fromIntegral (min 8 (gWave g0))
    move g (x, y0)
      | y + 7 >= groundY = g & boom x (groundY - 4) SmallBoom
      | isPlaying g && overlaps (bombRect (x, y)) (playerRect g) = killPlayer g
      | Set.member tip (gShields g) = g & chip tip
      | otherwise = g {gBombs = (x, y) : gBombs g}
      where
        y = y0 + speed * h
        tip = cellAt x (y + 7)

-- | Now and then the lowest alien of some column drops a bomb, often the
-- column above the player.
dropBombs :: Double -> Update
dropBombs h g
  | t > 0 = g {gBombTimer = t}
  | length (gBombs g) >= maxBombs || Set.null (gAliens g) = g {gBombTimer = 0.1}
  | otherwise =
      g & withRandom \p -> withRandom \q -> withRandom \r g' ->
        let column = if p < 0.35 then aimed else pick q columns
            row = maximum [rw | (c, rw) <- Set.toList (gAliens g), c == column]
            Rect ax ay aw ah = alienRect g (column, row)
         in g'
              { gBombs = (fromIntegral (floor (ax + aw / 2) :: Int), ay + ah) : gBombs g'
              , gBombTimer = (0.3 + r) * interval
              }
  where
    t = gBombTimer g - h
    maxBombs = min 5 (2 + gWave g `div` 2)
    interval = max 0.3 (1.2 - 0.1 * fromIntegral (gWave g))
    columns = Set.toList (Set.map fst (gAliens g))
    aimed = minimumBy (comparing (\c -> abs (columnX g c + 8 - gPlayerX g))) columns

-- | The swarm steps 2 pixels at a time, faster as it gets smaller. At an edge
-- it steps down instead and turns around. If it reaches the player, the game
-- is over.
march :: Double -> Update
march h g
  | Set.null (gAliens g) = g
  | t > 0 = g {gStepTimer = t}
  | lowest >= playerY = (killPlayer stepped) {gLives = 0}
  | otherwise = stepped
  where
    t = gStepTimer g - h
    count = Set.size (gAliens g)
    interval =
      max 0.016 ((0.02 + 0.5 * fromIntegral count / 55) * 0.9 ^ min 6 (gWave g - 1))
    columns = Set.map fst (gAliens g)
    left = columnX g (Set.findMin columns)
    right = columnX g (Set.findMax columns) + 16
    turn = (gDir g > 0 && right + 2 > worldW - 2) || (gDir g < 0 && left - 2 < 2)
    move
      | turn = \s -> s {gSwarmY = gSwarmY s + 8, gDir = negate (gDir s)}
      | otherwise = \s -> s {gSwarmX = gSwarmX s + 2 * gDir s}
    beat = [98, 87, 78, 73] !! gBeat g
    stepped =
      g {gStepTimer = interval, gBeat = (gBeat g + 1) `mod` 4}
        & move
        & play beat beat 0.09 Square
        & erodeShields
    lowest = maximum [bottom (alienRect stepped a) | a <- Set.toList (gAliens stepped)]

-- | Aliens that reach the shields eat through them.
erodeShields :: Update
erodeShields g
  | null low = g
  | otherwise = g {gShields = Set.filter (\c -> not (any (overlaps (cellRect c)) low)) (gShields g)}
  where
    low = filter ((>= shieldTop) . bottom) (map (alienRect g) (Set.toList (gAliens g)))

-- | Now and then a UFO crosses the top of the screen, from a random side.
moveUfo :: Double -> Update
moveUfo h g = case gUfo g of
  Just (x, v)
    | x < -20 || x > worldW + 4 -> g {gUfo = Nothing}
    | otherwise -> g {gUfo = Just (x + v * h, v)}
  Nothing
    | gUfoTimer g > h -> g {gUfoTimer = gUfoTimer g - h}
    | otherwise ->
        g & withRandom \p -> withRandom \q g' ->
          g' {gUfo = Just (if p < 0.5 then (-16, 40) else (worldW, -40)), gUfoTimer = 15 + 10 * q}
            & play 600 1200 0.6 Triangle

ageBooms :: Double -> Update
ageBooms h g = g {gBooms = [Boom x y (a + h) k | Boom x y a k <- gBooms g, a + h < lifetime k]}
  where
    lifetime (AlienBoom _) = 0.3
    lifetime SmallBoom = 0.2
    lifetime (UfoScore _) = 1.2

checkCleared :: Update
checkCleared g
  | isPlaying g && Set.null (gAliens g) = g {gPhase = WaveClear 0, gBombs = [], gShot = Nothing}
  | otherwise = g

--------------------------------------------------------------------------------
-- The browser: each import is a piece of JavaScript with a Haskell type.
-- $1, $2, ... are the arguments.

newtype Canvas = Canvas JSVal
newtype Context = Context JSVal

foreign import javascript unsafe "document.body.appendChild(document.createElement('canvas'))"
  newCanvas :: IO Canvas

foreign import javascript unsafe "$1.getContext('2d')"
  getContext :: Canvas -> IO Context

foreign import javascript unsafe "$1.width"
  getWidth :: Canvas -> IO Double

foreign import javascript unsafe "$1.height"
  getHeight :: Canvas -> IO Double

-- | Gives the canvas one pixel per screen pixel, now and after a resize.
foreign import javascript unsafe
  "const resize = () => { \
  \  $1.width = $1.clientWidth * devicePixelRatio; \
  \  $1.height = $1.clientHeight * devicePixelRatio; \
  \}; \
  \addEventListener('resize', resize); \
  \resize();"
  followWindowSize :: Canvas -> IO ()

-- | Scale, then offset.
foreign import javascript unsafe "$1.setTransform($2, 0, 0, $2, $3, $4)"
  setTransform :: Context -> Double -> Double -> Double -> IO ()

foreign import javascript unsafe "$1.fillStyle = $2"
  setFill :: Context -> JSVal -> IO ()

foreign import javascript unsafe "$1.fillRect($2, $3, $4, $5)"
  fillRect :: Context -> Double -> Double -> Double -> Double -> IO ()

-- | Font, alignment, text, x, y.
foreign import javascript unsafe
  "$1.font = $2; $1.textAlign = $3; $1.textBaseline = 'top'; $1.fillText($4, $5, $6);"
  fillText :: Context -> JSVal -> JSVal -> JSVal -> Double -> Double -> IO ()

-- | Keeps track of keys and touches. The touch screen is cut in three: left,
-- fire, right; touching either side also fires. M switches the sound off and on.
foreign import javascript unsafe
  "const keys = new Set(); let start = false; let touch = 0; \
  \const wake = () => { \
  \  try { if (!window.lambdaAudio) window.lambdaAudio = new AudioContext(); } catch (e) {} \
  \  if (window.lambdaAudio && window.lambdaAudio.state === 'suspended') window.lambdaAudio.resume(); \
  \}; \
  \addEventListener('keydown', e => { \
  \  if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Space'].includes(e.code)) e.preventDefault(); \
  \  if (!e.repeat && (e.code === 'Space' || e.code === 'Enter')) start = true; \
  \  if (!e.repeat && e.code === 'KeyM') window.lambdaMuted = !window.lambdaMuted; \
  \  keys.add(e.code); wake(); \
  \}); \
  \addEventListener('keyup', e => keys.delete(e.code)); \
  \addEventListener('blur', () => keys.clear()); \
  \const touches = e => { \
  \  if (e.target.tagName === 'A') return; \
  \  e.preventDefault(); touch = 0; \
  \  for (const t of e.touches) { \
  \    const f = t.clientX / innerWidth; \
  \    touch |= f < 0.35 ? 5 : f > 0.65 ? 6 : 4; \
  \  } \
  \}; \
  \addEventListener('touchstart', e => { touches(e); start = true; wake(); }, { passive: false }); \
  \for (const name of ['touchmove', 'touchend', 'touchcancel']) \
  \  addEventListener(name, touches, { passive: false }); \
  \const down = (...codes) => codes.some(c => keys.has(c)); \
  \window.lambdaInput = () => { \
  \  const bits = (down('ArrowLeft', 'KeyA') ? 1 : 0) | (down('ArrowRight', 'KeyD') ? 2 : 0) \
  \    | (down('Space', 'ArrowUp', 'KeyW', 'KeyZ') ? 4 : 0) | touch | (start ? 8 : 0); \
  \  start = false; \
  \  return bits; \
  \};"
  listenForInput :: IO ()

-- | Bits: 1 left, 2 right, 4 fire, 8 start pressed since the last call.
foreign import javascript unsafe "window.lambdaInput()"
  pollInput :: IO Int

-- | A short tone that slides from one frequency to another.
foreign import javascript unsafe
  "const a = window.lambdaAudio; \
  \if (a && !window.lambdaMuted) { \
  \  const o = a.createOscillator(), v = a.createGain(), t = a.currentTime; \
  \  o.type = ['square', 'sawtooth', 'triangle'][$4]; \
  \  o.frequency.setValueAtTime($1, t); \
  \  o.frequency.exponentialRampToValueAtTime($2, t + $3); \
  \  v.gain.setValueAtTime(0.05, t); \
  \  v.gain.exponentialRampToValueAtTime(0.0001, t + $3); \
  \  o.connect(v).connect(a.destination); \
  \  o.start(t); o.stop(t + $3); \
  \}"
  beep :: Double -> Double -> Double -> Int -> IO ()

foreign import javascript unsafe
  "try { return Number(localStorage.getItem('lambda-invaders-hi')) || 0; } catch (e) { return 0; }"
  loadHiScore :: IO Int

foreign import javascript unsafe
  "try { localStorage.setItem('lambda-invaders-hi', String($1)); } catch (e) {}"
  saveHiScore :: Int -> IO ()

foreign import javascript unsafe "Math.floor(Math.random() * 2147483647)"
  randomSeed :: IO Int

-- | Turns a Haskell function into a JavaScript function that the browser can
-- call. Its argument is the time in milliseconds.
foreign import javascript "wrapper sync"
  newFrameHandler :: (Double -> IO ()) -> IO JSVal

-- | Calls the handler before each repaint of the screen.
foreign import javascript unsafe
  "const loop = milliseconds => { $1(milliseconds); requestAnimationFrame(loop); }; \
  \requestAnimationFrame(loop);"
  animate :: JSVal -> IO ()

--------------------------------------------------------------------------------
-- Drawing

-- | A JavaScript string. The FFI passes strings as plain JavaScript values.
str :: String -> JSVal
str s = case toJSString s of JSString v -> v

black, white, green, red, purple :: JSVal
black = str "#000"
white = str "#fff"
green = str "#4dff6a"
red = str "#ff4040"
purple = str "#c08cff"

alienColour :: Int -> JSVal
alienColour 0 = str "#ff6ad5"
alienColour 1 = str "#5fd7ff"
alienColour _ = str "#ffe45f"

small, big :: JSVal
small = str "8px monospace"
big = str "bold 16px monospace"

leftAlign, centreAlign, rightAlign :: JSVal
leftAlign = str "left"
centreAlign = str "center"
rightAlign = str "right"

-- | Draws a sprite with its top left corner on whole pixels.
drawSprite :: Context -> Sprite -> Double -> Double -> IO ()
drawSprite ctx s x y =
  for_ (spriteRuns s) $ \(dx, dy, n) -> fillRect ctx (snap x + dx) (snap y + dy) n 1

fillBox :: Context -> Rect -> IO ()
fillBox ctx (Rect x y w h) = fillRect ctx x y w h

snap :: Double -> Double
snap v = fromIntegral (round v :: Int)

write :: Context -> JSVal -> JSVal -> String -> Double -> Double -> IO ()
write ctx font align s = fillText ctx font align (str s)

digits :: Int -> String
digits n = replicate (5 - length s) '0' ++ s
  where
    s = show n

render :: Canvas -> Context -> Game -> IO ()
render canvas ctx g = do
  cw <- getWidth canvas
  ch <- getHeight canvas
  setTransform ctx 1 0 0
  setFill ctx black
  fillRect ctx 0 0 cw ch
  -- Whole-number scaling keeps the pixels sharp.
  let fit = min (cw / worldW) (ch / worldH)
      s = if fit >= 1 then fromIntegral (floor fit :: Int) else fit
  setTransform ctx s (snap ((cw - s * worldW) / 2)) (snap ((ch - s * worldH) / 2))

  setFill ctx white
  write ctx small leftAlign "SCORE" 8 4
  write ctx small leftAlign (digits (gScore g)) 8 13
  write ctx small centreAlign "HI-SCORE" 112 4
  write ctx small centreAlign (digits (gHiScore g)) 112 13
  write ctx small rightAlign "WAVE" 216 4
  write ctx small rightAlign (show (gWave g)) 216 13

  case gPhase g of
    Title -> drawTitle ctx
    _ -> drawField ctx g

  setFill ctx green
  fillRect ctx 0 groundY worldW 1
  write ctx small leftAlign (show (max 0 (gLives g))) 8 241
  for_ [1 .. gLives g - 1] $ \i -> drawSprite ctx playerSprite (8 + 16 * fromIntegral i) 240

  case gPhase g of
    GameOver t -> do
      banner ctx "GAME OVER" 104
      when (t > 1) $ write ctx small centreAlign "PRESS SPACE OR TAP TO PLAY AGAIN" 112 126
    WaveClear _ -> banner ctx ("WAVE " ++ show (gWave g) ++ " CLEARED") 104
    _ -> pure ()

banner :: Context -> String -> Double -> IO ()
banner ctx s y = do
  setFill ctx black
  fillRect ctx 16 (y - 4) (worldW - 32) 24
  setFill ctx white
  write ctx big centreAlign s 112 y

drawTitle :: Context -> IO ()
drawTitle ctx = do
  setFill ctx green
  write ctx big centreAlign "LAMBDA INVADERS" 112 44
  setFill ctx red
  drawSprite ctx ufoSprite 72 84
  setFill ctx white
  write ctx small leftAlign "= ? MYSTERY" 100 84
  for_ [0, 1, 2] $ \k -> do
    let y = 104 + 18 * fromIntegral k
        w = spriteW (alienSprite k 0)
    setFill ctx (alienColour k)
    drawSprite ctx (alienSprite k 0) (80 - w / 2) y
    setFill ctx white
    write ctx small leftAlign ("= " ++ show (kindPoints k) ++ " POINTS") 100 y
  setFill ctx purple
  write ctx small centreAlign "ARROWS OR A/D MOVE   SPACE FIRES   M MUTES" 112 174
  write ctx small centreAlign "ON A TOUCH SCREEN: LEFT / FIRE / RIGHT" 112 186
  setFill ctx white
  write ctx small centreAlign "PRESS SPACE OR TAP TO PLAY" 112 210

drawField :: Context -> Game -> IO ()
drawField ctx g = do
  for_ (gUfo g) $ \(x, _) -> do
    setFill ctx red
    drawSprite ctx ufoSprite x ufoY

  for_ [0, 1, 2] $ \k -> do
    setFill ctx (alienColour k)
    for_ (Set.toList (gAliens g)) $ \a@(_, row) ->
      when (rowKind row == k) $ do
        let Rect x y _ _ = alienRect g a
        drawSprite ctx (alienSprite k (alienFrame g)) x y

  setFill ctx green
  for_ (Set.toList (gShields g)) (fillBox ctx . cellRect)

  case gPhase g of
    Dying t -> drawSprite ctx (playerDeathSprites !! (floor (t * 8) `mod` 2)) (gPlayerX g - 6) (playerY + 1)
    GameOver _ -> pure ()
    _ -> drawSprite ctx playerSprite (gPlayerX g - 6) playerY

  setFill ctx white
  for_ (gShot g) $ \(x, y) -> fillRect ctx (snap x) (snap y) 1 4
  for_ (gBombs g) $ \(x, y) ->
    drawSprite ctx (bombSprites !! (floor (y / 4) `mod` 2)) (x - 1) y

  for_ (gBooms g) $ \(Boom x y _ kind) -> case kind of
    AlienBoom k -> do
      setFill ctx (alienColour k)
      drawSprite ctx alienBoomSprite (x - 6) y
    SmallBoom -> do
      setFill ctx red
      drawSprite ctx smallBoomSprite (x - 3) (y - 3)
    UfoScore n -> do
      setFill ctx red
      write ctx small centreAlign (show n) x y

--------------------------------------------------------------------------------
-- The program

playSound :: Sound -> IO ()
playSound (Sound from to seconds wave) = beep from to seconds (fromEnum wave)

-- | Exported under the name "main", so that index.html can call it.
foreign export javascript "main sync"
  main :: IO ()

main :: IO ()
main = do
  canvas <- newCanvas
  ctx <- getContext canvas
  followWindowSize canvas
  listenForInput
  hi <- loadHiScore
  seed <- randomSeed
  state <- newIORef (newGame Title hi seed)
  lastTime <- newIORef Nothing
  handler <- newFrameHandler $ \milliseconds -> do
    let now = milliseconds / 1000
    previous <- readIORef lastTime
    writeIORef lastTime (Just now)
    -- After a pause (another tab, say) carry on instead of catching up.
    let dt = maybe 0 (\p -> min 0.05 (now - p)) previous
    bits <- pollInput
    let input = Input (testBit bits 0) (testBit bits 1) (testBit bits 2) (testBit bits 3)
    g <- readIORef state
    let g' = advance input dt g
    traverse_ playSound (reverse (gSounds g'))
    when (gHiScore g' /= gHiScore g) $ saveHiScore (gHiScore g')
    writeIORef state $! g' {gSounds = []}
    render canvas ctx g'
  animate handler
