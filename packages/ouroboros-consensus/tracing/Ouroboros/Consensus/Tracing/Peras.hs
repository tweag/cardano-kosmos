{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}
{-# LANGUAGE UndecidableInstances #-}
{-# OPTIONS_GHC -Wno-orphans #-}

module Ouroboros.Consensus.Tracing.Peras
  ( perasCertInclusionViewToJSON
  , perasVotingViewToJSON
  ) where

import Cardano.Logging (LogFormatting (..))
import Data.Aeson (Value (..), object, (.=))
import qualified Data.List.NonEmpty as NonEmpty
import Data.Proxy (Proxy (..))
import Data.Ratio (denominator, numerator)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as Text
import Data.Void (absurd)
import Ouroboros.Consensus.Block
import Ouroboros.Consensus.Block.SupportsPeras
import Ouroboros.Consensus.Committee.WFA (SeatIndex (..))
import qualified Ouroboros.Consensus.Peras.Cert.Inclusion as Inclusion
import qualified Ouroboros.Consensus.Peras.Error.V1 as V1
import Ouroboros.Consensus.Peras.Voting.Adapter (PerasConversionError (..))
import Ouroboros.Consensus.Peras.Voting.View
import Ouroboros.Consensus.Tracing.Committee ()
import Ouroboros.Consensus.Tracing.Render (renderHeaderHash)

--
-- What the decisions about votes and certificates are based on
--

-- | The inputs of the voting rules, complete enough to evaluate the rules again.
perasVotingViewToJSON ::
  forall cert blk.
  (ConvertRawHash blk, IsPerasCert cert blk) =>
  PerasVotingView cert blk ->
  Value
perasVotingViewToJSON
  PerasVotingView
    { perasParams
    , currRoundStartSlot
    , candidateMaxSlots
    , latestCertSeen
    , latestCertOnChainRound
    , candidateBlock
    } =
    object
      [ "params" .= perasParamsToJSON perasParams
      , "blockMaxSlots" .= unPerasBlockMaxSlots candidateMaxSlots
      , "roundStartSlot" .= unSlotNo currRoundStartSlot
      , "latestCertSeen" .= orNull seenToJSON latestCertSeen
      , "latestCertOnChainRound" .= orNull (Number . fromIntegral . unPerasRoundNo) latestCertOnChainRound
      , "candidate" .= pointToJSON (pcCandidate candidateBlock)
      , "candidateAge" .= case pcCandidateAge candidateBlock of
          PerasCandidateTooYoung -> String "tooYoung"
          PerasCandidateWithRightAge -> String "ok"
          PerasCandidateTooOld -> String "tooOld"
      ]
   where
    seenToJSON seen =
      object
        [ "round" .= unPerasRoundNo (getPerasCertRound (lcsCert seen))
        , "block" .= pointToJSON (getPerasCertPoint (lcsCert seen) :: Point blk)
        , "arrivalSlot" .= unSlotNo (lcsArrivalSlot seen)
        , "roundStartSlot" .= unSlotNo (lcsRoundStartSlot seen)
        , "extendedByCandidate" .= lcsCandidateBlockExtendsCert seen
        ]

-- | The inputs of the certificate inclusion rules.
perasCertInclusionViewToJSON ::
  forall cert blk.
  (ConvertRawHash blk, IsPerasCert cert blk) =>
  Inclusion.PerasCertInclusionView cert blk ->
  Value
perasCertInclusionViewToJSON view =
  object
    [ "params" .= perasParamsToJSON (Inclusion.perasParams view)
    , "latestCertSeen"
        .= object
          [ "round" .= unPerasRoundNo (Inclusion.lcsCertRound seen)
          , "block" .= pointToJSON (getPerasCertPoint (Inclusion.lcsCert seen) :: Point blk)
          ]
    , "latestCertOnChainRound"
        .= orNull
          (Number . fromIntegral . unPerasRoundNo . Inclusion.lcocRoundNo)
          (Inclusion.latestCertOnChain view)
    , "certFromTwoRoundsAgo" .= (rnd >= 2 && Set.member (rnd - 2) (Inclusion.certIds view))
    ]
 where
  seen = Inclusion.latestCertSeen view
  rnd = Inclusion.currRoundNo view

perasParamsToJSON :: PerasParams blk -> Value
perasParamsToJSON params =
  object
    [ "ignoranceRounds" .= unPerasIgnoranceRounds (perasIgnoranceRounds params)
    , "cooldownRounds" .= unPerasCooldownRounds (perasCooldownRounds params)
    , "certMaxRounds" .= unPerasCertMaxRounds (perasCertMaxRounds params)
    , "blockMinSlots" .= unPerasBlockMinSlots (perasBlockMinSlots params)
    , "certArrivalThreshold" .= unPerasCertArrivalThreshold (perasCertArrivalThreshold params)
    , "certBoost" .= unPerasWeight (perasWeight params)
    , "quorum" .= renderRational quorum
    , "bootstrapRound" .= case perasBootstrapStatus params of
        PerasBootstrapDisabled -> Null
        PerasBootstrapEnabled rnd -> Number (fromIntegral (unPerasRoundNo rnd))
    ]
 where
  quorum =
    unPerasQuorumWeightThreshold (perasQuorumWeightThreshold params)
      + unPerasQuorumWeightThresholdSafetyMargin (perasQuorumWeightThresholdSafetyMargin params)

-- | Exact, unlike a JSON number.
renderRational :: Rational -> Text
renderRational q = Text.pack (show (numerator q) <> "/" <> show (denominator q))

-- | As @hash\@slot@, like other blocks in the traces, or @genesis@.
pointToJSON :: forall blk. ConvertRawHash blk => Point blk -> Value
pointToJSON = \point -> String $ case point of
  GenesisPoint -> "genesis"
  BlockPoint slot hash ->
    renderHeaderHash (Proxy @blk) hash <> "@" <> Text.pack (show (unSlotNo slot))

orNull :: (a -> Value) -> WithOrigin a -> Value
orNull f = withOrigin Null f

--
-- instances for PerasError
--

instance LogFormatting (VoidPerasError blk) where
  forMachine _dtal = absurd . unVoidPerasError

instance
  LogFormatting (PerasVotingCommitteeError blk) =>
  LogFormatting (V1.PerasError blk)
  where
  forMachine dtal (V1.PerasVotingWFAError e) =
    mconcat
      [ "kind" .= String "PerasVotingWFAError"
      , forMachine dtal e
      ]
  forMachine dtal (V1.PerasVotingCommitteeError e) =
    mconcat
      [ "kind" .= String "PerasVotingCommitteeError"
      , forMachine dtal e
      ]
  forMachine dtal (V1.PerasVotingConversionError e) =
    mconcat
      [ "kind" .= String "PerasVotingConversionError"
      , forMachine dtal e
      ]
  forMachine _dtal (V1.PerasQuorumNotReachedError e) =
    mconcat
      [ "kind" .= String "PerasQuorumNotReachedError"
      , "voteWeight" .= unVoteWeight e
      ]
  forMachine _dtal (V1.PerasCertTooLargeError limit actual) =
    mconcat
      [ "kind" .= String "PerasCertTooLargeError"
      , "limit" .= unPerasCertSize limit
      , "actual" .= unPerasCertSize actual
      ]
  forMachine _dtal (V1.PerasTemporaryPublicKeyHackError e) =
    mconcat
      [ "kind" .= String "PerasTemporaryPublicKeyHackError"
      , "message" .= e
      ]
  forMachine _dtal (V1.PerasTemporaryCertInBlockError e) =
    mconcat
      [ "kind" .= String "PerasTemporaryCertInBlockError"
      , "message" .= e
      ]

instance LogFormatting PerasConversionError where
  forMachine _dtal (EveryoneVotesButFoundNonPersistentVoterInVote seatIndex) =
    mconcat
      [ "kind" .= String "EveryoneVotesButFoundNonPersistentVoterInVote"
      , "seatIndex" .= unSeatIndex seatIndex
      ]
  forMachine _dtal (EveryoneVotesButFoundNonPersistentVotersInCert seatIndices) =
    mconcat
      [ "kind" .= String "EveryoneVotesButFoundNonPersistentVotersInCert"
      , "seatIndices" .= fmap unSeatIndex (NonEmpty.toList seatIndices)
      ]
  forMachine _dtal (SeatIndexOverflowError word64) =
    mconcat
      [ "kind" .= String "SeatIndexOverflowError"
      , "seatIndex" .= word64
      ]
  forMachine _dtal (CryptoError msg) =
    mconcat
      [ "kind" .= String "CryptoError"
      , "message" .= msg
      ]
