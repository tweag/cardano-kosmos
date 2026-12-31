{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# OPTIONS_GHC -Wno-orphans #-}

-- | Instances that the model needs. Written by hand: the original module also has
-- the JSON format of the conformance tests, which is not needed here.
module Test.Consensus.Peras.Spec.Orphans () where

import Test.Consensus.Peras.Spec.Block
import Test.Consensus.Peras.Spec.Chain
import Test.Consensus.Peras.Spec.Crypto
import Test.Consensus.Peras.Spec.Numbering

deriving instance Show (Hash a)
deriving instance Show MembershipProof
deriving instance Show LeadershipProof
deriving instance Show Signature
deriving instance Ord Signature
deriving instance Show Certificate
deriving instance Show Block
deriving instance Show Vote

deriving newtype instance Num SlotNumber
deriving newtype instance Num RoundNumber

-- | As @hashPayload@ in the model.
instance Hashable Payload where
  hash _ = MkHash emptyBS
