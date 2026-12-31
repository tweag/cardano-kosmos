{-# LANGUAGE NamedFieldPuns #-}

-- | A real node that takes part in Peras, with peers that cast scripted votes.
--
-- The node is the one of "Test.Consensus.Leios.NodeUnderTest", with Peras
-- enabled: its own voting thread decides whether to vote, and it gets the votes
-- of the others over vote diffusion, verifies them and aggregates them into
-- certificates. Only the crypto is mocked.
--
-- The voting committee has four seats of equal weight, and a quorum takes three
-- of them.
module Test.Consensus.Peras.Node (tests) where

import Control.Monad (forM, forM_)
import Control.Monad.Class.MonadTime.SI (diffTime)
import Control.Monad.IOSim (IOSim, runSimOrThrow)
import Data.Foldable (toList)
import Data.List (sortOn)
import qualified Data.List.NonEmpty as NE
import qualified Data.Map.Strict as Map
import Data.Word (Word64)
import Ouroboros.Consensus.Block
import Ouroboros.Consensus.Block.SupportsPeras
import Ouroboros.Consensus.BlockchainTime.WallClock.Types (WithArrivalTime (..))
import Ouroboros.Consensus.Node.Tracers (Tracers' (..), nullTracers)
import Ouroboros.Consensus.Peras.Cert.Mock (MockPerasCert (..))
import Ouroboros.Consensus.Peras.Params
import Ouroboros.Consensus.Peras.Vote.Mock (MockPerasVote (..))
import Ouroboros.Consensus.Peras.Voting.Trace (TracePerasVoteForgingEvent (..))
import Ouroboros.Consensus.Peras.Weight (weightBoostOfPoint)
import qualified Ouroboros.Consensus.Storage.ChainDB.API as ChainDB
import Ouroboros.Consensus.Util.IOLike
import Ouroboros.Network.BlockFetch.ConsensusInterface (WithFingerprint (..))
import Test.Consensus.Leios.Environment
import Test.Consensus.Leios.NodeUnderTest
import Test.Consensus.Leios.TestBlock
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.HUnit (testCase, (@?=))
import Test.Util.Tracer (recordingTracerTVar)

tests :: TestTree
tests =
  testGroup
    "Peras node"
    [ testCase "votes, forms a certificate with its peers' votes, and votes again" $
        runNode (Just 0) [1, 2]
          @?= [ RoundOutcome
                  { roundNo
                  , nodeVotes = [(candidateOf roundNo, 0)]
                  , votesHeld = [0, 1, 2]
                  , latestCertSeen = Just (roundNo, candidateOf roundNo, [0, 1, 2])
                  , candidateBoost = boost
                  }
              | roundNo <- [1 .. 4]
              ]
    , testCase "forms no certificate short of a quorum, and next votes after a cooldown" $
        runNode (Just 0) [1]
          @?= [ RoundOutcome
                  { roundNo
                  , nodeVotes = [(candidateOf roundNo, 0) | roundNo `elem` [1, 4]]
                  , votesHeld = [0 | roundNo `elem` [1, 4]] <> [1]
                  , latestCertSeen = Nothing
                  , candidateBoost = PerasWeight 0
                  }
              | roundNo <- [1 .. 4]
              ]
    , testCase "forms a certificate from its peers' votes alone if it has no pool" $
        runNode Nothing [1, 2, 3]
          @?= [ RoundOutcome
                  { roundNo
                  , nodeVotes = []
                  , votesHeld = [1, 2, 3]
                  , latestCertSeen = Just (roundNo, candidateOf roundNo, [1, 2, 3])
                  , candidateBoost = boost
                  }
              | roundNo <- [1 .. 4]
              ]
    ]
 where
  boost = perasWeight perasParams

-- | What the node did in a round, and what it held at the end of it.
data RoundOutcome = RoundOutcome
  { roundNo :: PerasRoundNo
  , nodeVotes :: [(Point Blk, Word64)]
  -- ^ The votes the node cast in this round, each with its seat.
  , votesHeld :: [Word64]
  -- ^ The seats of this round's votes the node holds, its own and its peers'.
  , latestCertSeen :: Maybe (PerasRoundNo, Point Blk, [Word64])
  -- ^ The round, the boosted block and the voters' seats.
  , candidateBoost :: PerasWeight
  -- ^ The boost of this round's candidate.
  }
  deriving (Eq, Show)

-- | Run the node through rounds 1 to 4, casting votes from the given seat, if
-- any, with one peer for each of the other given seats. Each peer votes in every
-- round, one and a half slots into it, for the block an honest voter would.
runNode :: Maybe Word64 -> [Word64] -> [RoundOutcome]
runNode nodeSeat peerSeats = runSimOrThrow $ do
  (tracer, getTrace) <- recordingTracerTVar
  withNodePeras
    nullTracers{perasVoteForgingTracer = tracer}
    perasParams
    ((testPerasPools NE.!!) . fromIntegral <$> nodeSeat)
    $ \node -> withVoters node peerSeats $ \voters -> do
      snapshots <- fmap concat . forM (sortOn fst (blockEvents ++ voteEvents)) $ \(time, event) -> do
        sleepUntil time
        case event of
          NewBlock predecessor blk -> [] <$ addBlocksAfter node predecessor [blk]
          PeersVote roundNo -> do
            forM_ voters $ \(seat, votes) ->
              castPerasVotes
                votes
                [ MockPerasVote
                    { mockVoteRound = roundNo
                    , mockVoteBlock = candidateOf roundNo
                    , mockVoteSeatIndex = PerasSeatIndex (fromIntegral seat)
                    }
                ]
            pure []
          RoundEnds roundNo -> do
            (voteIds, cert, weights) <-
              atomically $
                (,,)
                  <$> ChainDB.getPerasVoteIds (nodeChainDB node)
                  <*> ChainDB.getLatestPerasCertSeen (nodeChainDB node)
                  <*> ChainDB.getPerasWeightSnapshot (nodeChainDB node)
            pure
              [
                ( roundNo
                , [seatNo (pviSeatIndex v) | v <- toList voteIds, pviRoundNo v == roundNo]
                , cert
                , weightBoostOfPoint (forgetFingerprint weights) (candidateOf roundNo)
                )
              ]
      trace <- getTrace
      pure
        [ RoundOutcome
            { roundNo
            , nodeVotes =
                [ (mockVoteBlock vote, seatNo (mockVoteSeatIndex vote))
                | TracePerasVotingForgedVote _ v <- trace
                , let vote = vpvVote (forgetArrivalTime v)
                , mockVoteRound vote == roundNo
                ]
            , votesHeld
            , latestCertSeen = describeCert . vpcCert . forgetArrivalTime <$> cert
            , candidateBoost
            }
        | (roundNo, votesHeld, cert, candidateBoost) <- snapshots
        ]
 where
  blockEvents =
    [ (slotTime (blockSlot blk), NewBlock predecessor blk)
    | (predecessor, blk) <- zip (Origin : map NotOrigin chain) chain
    ]
  voteEvents =
    concat
      [ [ (slotTime (roundStart roundNo) + 1.5, PeersVote roundNo)
        , (slotTime (roundStart (succ roundNo)) - 0.5, RoundEnds roundNo)
        ]
      | roundNo <- [1 .. 4]
      ]
  describeCert cert =
    (mockCertRound cert, mockCertBlock cert, seatNo <$> toList (mockCertVoters cert))
  seatNo = fromIntegral . unPerasSeatIndex

data Event
  = NewBlock (WithOrigin Blk) Blk
  | PeersVote PerasRoundNo
  | RoundEnds PerasRoundNo

-- | Connect one peer for each seat to the node. Fails if a connection does not
-- last until the end, as the votes of its peer would then be missing.
withVoters ::
  NodeUnderTest (IOSim s) ->
  [Word64] ->
  ([(Word64, EnvPerasVotes (IOSim s))] -> IOSim s a) ->
  IOSim s a
withVoters node seats body = go seats []
 where
  go [] voters = body voters
  go (seat : rest) voters = do
    votes <- newEnvPerasVotes
    withNodeVsPerasEnvConnection node (PeerAddr (fromIntegral seat)) voter votes $ \conn -> do
      result <- go rest ((seat, votes) : voters)
      forM_ (Map.toList (connNodeInitiators conn)) $ \(num, getResult) -> do
        ended <- atomically $ (Just <$> getResult) `orElse` pure Nothing
        forM_ ended $ \r ->
          throwIO . userError $
            "the node's client of protocol "
              <> show num
              <> " to the voter of seat "
              <> show seat
              <> " ended: "
              <> either show (const "without an error") r
      pure result
  voter =
    EnvPeer
      { epChainSyncServer = quietChainSyncServer
      , epLeiosNotifyServer = \_chan -> atomically retry
      , epLeiosNotifyClient = Nothing
      , epLeiosFetchServer = silentLeiosFetchServer node
      , epLeiosFetchClient = Nothing
      }

-- | The bootstrap round is the first that can have a candidate, and three of the
-- four seats are a quorum.
perasParams :: PerasParams Blk
perasParams =
  defaultPerasParams
    { perasIgnoranceRounds = PerasIgnoranceRounds 2
    , perasCooldownRounds = PerasCooldownRounds 3
    , perasBlockMinSlots = PerasBlockMinSlots minAge
    , perasCertMaxRounds = PerasCertMaxRounds 2
    , perasCertArrivalThreshold = PerasCertArrivalThreshold 7
    , perasWeight = PerasWeight 2
    , perasQuorumWeightThreshold = PerasQuorumWeightThreshold 0.75
    , perasQuorumWeightThresholdSafetyMargin = PerasQuorumWeightThresholdSafetyMargin 0
    , perasBootstrapStatus = PerasBootstrapEnabled 1
    }

minAge :: Word64
minAge = 5

-- | A block every four slots, until the end of round 4. None is exactly
-- 'minAge' old when a round starts.
chain :: [Blk]
chain =
  zipWith setSlot [1, 5 .. 97] $ iterate successorLeiosBlock (firstLeiosBlock 0)

-- | The block to vote for in the round: the latest that is old enough.
candidateOf :: PerasRoundNo -> Point Blk
candidateOf roundNo =
  blockPoint . last $
    takeWhile (\blk -> blockSlot blk + SlotNo minAge <= roundStart roundNo) chain

roundStart :: PerasRoundNo -> SlotNo
roundStart (PerasRoundNo r) = SlotNo (20 * r)

-- | When the slot starts: slots last a second, and the first starts with the
-- simulation.
slotTime :: SlotNo -> DiffTime
slotTime = fromIntegral . unSlotNo

sleepUntil :: DiffTime -> IOSim s ()
sleepUntil time = do
  now <- getMonotonicTime
  threadDelay (time - diffTime now (Time 0))
