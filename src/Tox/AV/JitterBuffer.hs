{-# LANGUAGE StrictData #-}
-- | Reorder incoming audio frames and skip missing gaps after enough later
-- frames arrive.
module Tox.AV.JitterBuffer
  ( JitterBuffer
  , empty
  , insert
  , drain
  , depth
  , window
  ) where

import qualified Data.Map.Strict as Map
import           Data.Word       (Word16)

import           Tox.AV.RTP      (ahead)

data JitterBuffer a = JitterBuffer
  { bufferNext   :: Maybe Word16
  , bufferFrames :: Map.Map Word16 a
  }

empty :: JitterBuffer a
empty = JitterBuffer Nothing Map.empty

-- | Number of later frames buffered before treating a missing frame as lost.
depth :: Int
depth = 3

-- | A frame further ahead than this starts the buffer over from it.
window :: Int
window = 16

-- | Insert a frame. Late and repeated frames are dropped.
insert :: Word16 -> a -> JitterBuffer a -> JitterBuffer a
insert sequ frame buffer = case bufferNext buffer of
  Nothing -> JitterBuffer (Just sequ) (Map.singleton sequ frame)
  Just next
    | distance < 0 -> buffer
    | distance >= window -> JitterBuffer (Just sequ) (Map.singleton sequ frame)
    | otherwise -> buffer { bufferFrames = Map.insertWith (\_ old -> old) sequ frame (bufferFrames buffer) }
    where
      distance = ahead next sequ

-- | Drain playable frames in sequence order using 'Nothing' for lost frames.
drain :: JitterBuffer a -> ([(Word16, Maybe a)], JitterBuffer a)
drain buffer = case bufferNext buffer of
  Nothing -> ([], buffer)
  Just next -> case Map.lookup next frames of
    Just frame -> played (Just frame)
    Nothing
      | waiting >= depth -> played Nothing
      | otherwise -> ([], buffer)
    where
      frames = bufferFrames buffer
      waiting = maximum (0 : map (ahead next) (Map.keys frames))
      played frame =
        let (rest, buffer') = drain (JitterBuffer (Just (next + 1)) (Map.delete next frames))
        in ((next, frame) : rest, buffer')
