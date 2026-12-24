{-# LANGUAGE NamedFieldPuns #-}

-- | Test that a 'PerasEpochContextResolver' lagging behind the present, such as
-- the one of the immutable tip, can be ticked to the round to resolve.
--
-- NOTE: the summary of 'TestBlock' is unbounded, so these tests don't cover
-- rounds that are past the horizon of the state.
module Test.Consensus.Peras.ContextResolver (tests) where

import Data.Either (isRight)
import Data.Maybe (isNothing)
import Data.Word (Word64)
import Ouroboros.Consensus.Block (SlotNo (..))
import Ouroboros.Consensus.Ledger.Abstract
  ( ComputeLedgerEvents (OmitLedgerEvents)
  , EmptyMK
  , applyChainTick
  , convertMapKind
  , tickThenReapply
  )
import Ouroboros.Consensus.Ledger.Extended
  ( ExtLedgerCfg (..)
  , ExtLedgerState (..)
  , Ticked (..)
  )
import Ouroboros.Consensus.Ledger.Peras (PerasState (..))
import Ouroboros.Consensus.Peras.Context
  ( PerasEpochContextResolver
  , PerasEpochContextResolverHandle (..)
  , perasEpochContextResolverAtRound
  , perasEpochContextResolverBounds
  , resolveRoundNo
  , resolveRoundNoWithHandle
  )
import Ouroboros.Consensus.Peras.Types (PerasRoundNo (..))
import Ouroboros.Consensus.Util.IOLike (atomically)
import Test.QuickCheck
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.QuickCheck (testProperty)
import Test.Util.TestBlock
  ( TestBlock
  , TestBlockWith (tbSlot)
  , firstBlock
  , singleNodeTestConfig
  , testInitExtLedger
  )

tests :: TestTree
tests =
  testGroup
    "PerasEpochContextResolver"
    [ testProperty "No round can be resolved from the origin" prop_origin
    , testProperty "Ticking to a round matches ticking the ledger state" prop_matchesLedgerTicking
    , testProperty "Ticking to a round covers the epoch of the round" prop_bounds
    , testProperty "The handle resolves rounds of epochs after the state" prop_handle
    ]

{-------------------------------------------------------------------------------
  Time parameters of 'singleNodeTestConfig', see 'defaultEraParams' (k = 4)
-------------------------------------------------------------------------------}

slotsPerRound, roundsPerEpoch, slotsPerEpoch :: Word64
slotsPerRound = 8
roundsPerEpoch = 5
slotsPerEpoch = slotsPerRound * roundsPerEpoch

roundStart :: PerasRoundNo -> SlotNo
roundStart (PerasRoundNo r) = SlotNo (r * slotsPerRound)

epochOfRound :: PerasRoundNo -> Word64
epochOfRound (PerasRoundNo r) = r `div` roundsPerEpoch

epochOfSlot :: SlotNo -> Word64
epochOfSlot (SlotNo s) = s `div` slotsPerEpoch

{-------------------------------------------------------------------------------
  Setup
-------------------------------------------------------------------------------}

data Setup = Setup
  { tipSlot :: SlotNo
  -- ^ Slot of the only block of the chain
  , roundNo :: PerasRoundNo
  -- ^ Round to resolve
  }
  deriving Show

instance Arbitrary Setup where
  arbitrary =
    Setup
      <$> (SlotNo <$> choose (0, 4 * slotsPerEpoch - 1))
      <*> (PerasRoundNo <$> choose (0, 7 * roundsPerEpoch - 1))
  shrink Setup{tipSlot = SlotNo s, roundNo = PerasRoundNo r} =
    [Setup (SlotNo s') (PerasRoundNo r) | s' <- shrink s]
      <> [Setup (SlotNo s) (PerasRoundNo r') | r' <- shrink r]

originState :: ExtLedgerState TestBlock EmptyMK
originState = convertMapKind testInitExtLedger

-- | The state after applying a single block at the given slot
stateAt :: SlotNo -> ExtLedgerState TestBlock EmptyMK
stateAt slot =
  convertMapKind $
    tickThenReapply
      OmitLedgerEvents
      (ExtLedgerCfg singleNodeTestConfig)
      (firstBlock 0){tbSlot = slot}
      (convertMapKind originState)

resolverOf :: ExtLedgerState TestBlock EmptyMK -> PerasEpochContextResolver TestBlock
resolverOf = perasEpochContextResolver . perasState

resolverAtRound ::
  ExtLedgerState TestBlock EmptyMK ->
  PerasRoundNo ->
  Maybe (PerasEpochContextResolver TestBlock)
resolverAtRound st =
  perasEpochContextResolverAtRound
    singleNodeTestConfig
    (ledgerState st)
    (headerState st)
    (resolverOf st)

tabulateSetup :: Setup -> Property -> Property
tabulateSetup Setup{tipSlot, roundNo} =
  tabulate "Epoch of the round relative to the state" [relativeEpoch]
 where
  relativeEpoch = case compare (epochOfRound roundNo) (epochOfSlot tipSlot) of
    LT -> "earlier"
    EQ -> "same"
    GT
      | epochOfRound roundNo == epochOfSlot tipSlot + 1 -> "next"
      | otherwise -> "later"

{-------------------------------------------------------------------------------
  Properties
-------------------------------------------------------------------------------}

-- | There is no block to tick from, so the resolver stays in its error state.
prop_origin :: Setup -> Property
prop_origin Setup{roundNo} =
  counterexample "resolver ticked from the origin" $
    isNothing (resolverAtRound originState roundNo)

-- | The resolver is ticked iff the round starts after the state, and the result
-- is the resolver of the 'ExtLedgerState' ticked to the start of the round.
prop_matchesLedgerTicking :: Setup -> Property
prop_matchesLedgerTicking setup@Setup{tipSlot, roundNo} =
  tabulateSetup setup $
    resolverAtRound st roundNo === expected
 where
  st = stateAt tipSlot
  expected
    | tipSlot < roundStart roundNo =
        Just . perasEpochContextResolver . tickedPerasState $
          applyChainTick
            OmitLedgerEvents
            (ExtLedgerCfg singleNodeTestConfig)
            (roundStart roundNo)
            st
    | otherwise = Nothing

-- | The ticked resolver covers the epoch of the round. It also covers the epoch
-- of the state, unless entire epochs were skipped in between.
prop_bounds :: Setup -> Property
prop_bounds setup@Setup{tipSlot, roundNo} =
  tabulateSetup setup $
    (perasEpochContextResolverBounds <$> resolverAtRound (stateAt tipSlot) roundNo)
      === expected
 where
  tipEpoch = epochOfSlot tipSlot
  roundEpoch = epochOfRound roundNo
  firstEpoch = if roundEpoch == tipEpoch + 1 then tipEpoch else roundEpoch
  expected
    | tipSlot < roundStart roundNo =
        Just
          ( PerasRoundNo (firstEpoch * roundsPerEpoch)
          , PerasRoundNo ((roundEpoch + 1) * roundsPerEpoch)
          )
    | otherwise = Nothing

-- | Without ticking, only the rounds of the epoch of the state are resolved. With
-- ticking, those of later epochs are too. Otherwise, the error is the one of the
-- resolver that was not ticked.
prop_handle :: Setup -> Property
prop_handle setup@Setup{tipSlot, roundNo} =
  tabulateSetup setup $ ioProperty $ do
    resolved <- atomically $ resolveRoundNoWithHandle handle roundNo
    pure $
      conjoin
        [ counterexample "without ticking" $
            isRight unticked === (epochOfRound roundNo == epochOfSlot tipSlot)
        , counterexample "with ticking" $
            isRight resolved === (epochOfRound roundNo >= epochOfSlot tipSlot)
        , counterexample "reported error" $
            case (unticked, resolved) of
              (Left err, Left err') -> err' === err
              _ -> property True
        ]
 where
  st = stateAt tipSlot
  unticked = resolveRoundNo (resolverOf st) roundNo
  handle =
    PerasEpochContextResolverHandle
      { getPerasEpochContextResolver = pure (resolverOf st)
      , getPerasEpochContextResolverAtRound = pure . resolverAtRound st
      }
