-- | Options related to Leios
module Cardano.Configuration.File.Leios
  ( LeiosConfiguration (..)
  , LeiosAnnouncementAgeLimits (..)
  ) where

import Autodocodec
import Cardano.Configuration.Basic
  ( nonNegativeDiffTimeCodec
  , optionalFieldStrict
  )
import Cardano.Ledger.BaseTypes (StrictMaybe (..))
import Data.Aeson (FromJSON, ToJSON)
import Data.Time.Clock (DiffTime)
import GHC.Generics (Generic)

-- | The Leios configuration. Each option is optional by nature: left out, the
-- node runs with the consensus default, which is not this package's to state.
-- So the section has no defaults in @defaults\/@, and no @f@ parameter: the
-- configuration file's form is already the resolved form.
data LeiosConfiguration = LeiosConfiguration
  { leiosAnnouncementAgeLimits :: StrictMaybe LeiosAnnouncementAgeLimits
  -- ^ How old an announcement the node relays, and accepts from its upstream
  -- peers.
  }
  deriving (Generic, Show)
  deriving (FromJSON, ToJSON) via (Autodocodec LeiosConfiguration)

instance HasCodec LeiosConfiguration where
  codec =
    object "LeiosConfiguration" $
      LeiosConfiguration
        <$> optionalFieldStrict
          "AnnouncementAgeLimits"
          ( "How old an announcement the node relays, and accepts from its upstream peers."
              <> " Left out, the consensus defaults apply (300 and 600 seconds). A network whose"
              <> " immutable tip is only minutes old, such as a test network, needs smaller ones"
          )
          .= leiosAnnouncementAgeLimits

-- | How old an announcement the node relays, and accepts. Both limits are
-- stated together, since consensus takes them as one value, and the receive
-- limit must exceed the send limit, which cannot be negative.
data LeiosAnnouncementAgeLimits = LeiosAnnouncementAgeLimits
  { announcementAgeSend :: DiffTime
  -- ^ The node neither relays an announcement older than this, nor offers at
  -- its point.
  , announcementAgeReceive :: DiffTime
  -- ^ The node disconnects an upstream peer that relays an announcement older
  -- than this.
  }
  deriving (Generic, Show)
  deriving (FromJSON, ToJSON) via (Autodocodec LeiosAnnouncementAgeLimits)

-- | The parser rejects a receive limit that does not exceed the send limit.
-- The schema cannot compare two values, so it states only that neither is
-- negative.
instance HasCodec LeiosAnnouncementAgeLimits where
  codec =
    bimapCodec receiveAboveSend id $
      object "AnnouncementAgeLimits" $
        LeiosAnnouncementAgeLimits
          <$> requiredFieldWith
            "Send"
            nonNegativeDiffTimeCodec
            "The node neither relays an announcement older than this, in seconds, nor offers at its point"
            .= announcementAgeSend
          <*> requiredFieldWith
            "Receive"
            nonNegativeDiffTimeCodec
            ( "The node disconnects an upstream peer that relays an announcement older than this,"
                <> " in seconds. It must exceed Send"
            )
            .= announcementAgeReceive
   where
    receiveAboveSend l
      | announcementAgeReceive l > announcementAgeSend l = Right l
      | otherwise =
          Left
            ( "Receive ("
                <> show (announcementAgeReceive l)
                <> ") must exceed Send ("
                <> show (announcementAgeSend l)
                <> ")"
            )
