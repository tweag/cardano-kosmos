-- | What the model expects from the cryptography. Written by hand: the original
-- module uses the prototype of a node, which is not needed to evaluate the rules.
module Test.Consensus.Peras.Spec.Foreign
  ( checkLeadershipProof
  , checkSignedBlock
  , checkSignedVote
  , createLeadershipProof
  , createMembershipProof
  , createSignedBlock
  , createSignedVote
  , mkParty
  ) where

import Test.Consensus.Peras.Spec.Block
import Test.Consensus.Peras.Spec.Chain
import Test.Consensus.Peras.Spec.Crypto
import Test.Consensus.Peras.Spec.Numbering

checkSignedBlock :: Block -> Bool
checkSignedBlock _ = True

checkSignedVote :: Vote -> Bool
checkSignedVote _ = True

checkLeadershipProof :: LeadershipProof -> Bool
checkLeadershipProof _ = True

createSignedBlock ::
  Party ->
  SlotNumber ->
  Hash Block ->
  Maybe Certificate ->
  LeadershipProof ->
  Hash Payload ->
  Block
createSignedBlock _ _ _ _ _ _ = notSupported "createSignedBlock"

createSignedVote ::
  Party -> RoundNumber -> Hash Block -> MembershipProof -> VotingWeight -> Vote
createSignedVote _ _ _ _ _ = notSupported "createSignedVote"

createLeadershipProof :: SlotNumber -> [Party] -> LeadershipProof
createLeadershipProof _ _ = notSupported "createLeadershipProof"

createMembershipProof :: RoundNumber -> [Party] -> MembershipProof
createMembershipProof _ _ = notSupported "createMembershipProof"

mkParty :: PartyId -> [SlotNumber] -> [RoundNumber] -> Party
mkParty _ _ _ = notSupported "mkParty"

notSupported :: String -> a
notSupported what =
  error $ what <> ": the tests only evaluate the rules of the model, not its transitions"
