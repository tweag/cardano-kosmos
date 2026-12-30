------------------------------ MODULE Peras ------------------------------
(*
  A TLA+ model of the Peras protocol, for model checking with TLC.

  Scope: docs/peras-verification-plan.md, step 2 ("Model-check the
  protocol"): 3-4 nodes, small K, R and A, an adversary that can delay,
  withhold, equivocate and split votes, and an environment that can crash
  and restart nodes and partition the network.

  Sources of the rules, in order of authority for this model:
  - the executable model of peras-design (branch qnikst/cip-addition,
    peras-design#249), vendored into this repository by
    scripts/vendor-peras-spec.sh as Test.Consensus.Peras.Spec.*;
  - peras-trace-analyzer/rules.py, which is tested against that model;
  - the Haskell implementation in packages/ouroboros-consensus.
  Where they disagree (gap G6 of the verification plan), a CONSTANTS
  flag selects the version; see README.md.

  Properties checked (IDs of docs/peras-verification-plan.md):
  - S1: at most one block is certified per round (invariant S1).
  - S2: an honest pool casts at most one vote per round (invariant S2).
        Restarting within the first slot of a round breaks it: gap G5.
  - S3: honest nodes vote only if the rules pass. The invariant S3everSeen
        checks each vote against the latest certificate the node has EVER
        seen, not only the one in its current memory. Restarting forgets
        the latest certificate seen: gap G4. So does not taking them from
        blocks, with CertsFromBlocks = FALSE: gap G9. Requires History = TRUE.
  - S5: a certificate in a block is valid, newer than the last one on
        chain, and from a round in [r-A, r] (invariant S5, for the blocks
        that honest nodes have; the adversary forges no invalid blocks, as
        they would have no effect).
  - S8: a certificate released late cannot overturn the chain that a node
        votes for when it leaves a cooldown (invariant S8, History = TRUE).
  - L3, L5: bounded versions, for Synchronous = TRUE (invariants
        L3bounded, L5notHalted).

  Abstractions, to keep the state space finite and small:
  - one global slot, shared by all nodes, as in the Agda model;
  - blocks are identified by numbers; signatures and hashes are abstracted
    away (the adversary cannot forge those of honest nodes);
  - there are no messages: a node takes a vote, certificate or block from
    any node that has it and can be reached, as diffusion pulls them. Any
    delay is possible, unless Synchronous is TRUE. Items are thus relayed,
    arrive in any order, and a restarted node can get them again. A block
    waits for its parent;
  - the adversarial nodes work together, see everything at once, and give
    an item to whom and when they like, across a partition as well;
  - the partition is a wall between the nodes in Isolated and the rest.
*)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
  N,                    \* number of nodes; Node == 1..N
  Honest,               \* subset of Node; the rest is the adversary
  AdvW,                 \* weight of each adversarial node; honest nodes weigh 1
  U,                    \* slots per round
  L,                    \* minimum block age, in slots
  Lmax,                 \* maximum block age, in slots
  A,                    \* certificate expiry, in rounds
  R,                    \* ignorance period, in rounds
  K,                    \* cooldown period, in rounds
  B,                    \* certificate boost
  Tau,                  \* quorum threshold, as a weight
  Delta,                \* VR-1A arrival deadline, in slots
  Rboot,                \* bootstrap round; -1 for none
  MaxSlot,              \* bound on slots (state space bound)
  MaxBlock,             \* bound on blocks (state space bound)
  MaxAdvBlock,          \* bound on the blocks of the adversary
  MaxCooldown,          \* L3bounded: rounds without a new certificate
  Horizon,              \* forecast horizon, in slots; a node cannot forge
                        \* on a chain whose tip is older than this
  AllowCrash,           \* BOOLEAN: crash and restart actions are enabled
  PersistCerts,         \* BOOLEAN: certificates seen survive a restart (as in
                        \* the draft ouroboros-consensus#2564) or not (code)
  PersistVotes,         \* BOOLEAN: votes survive a restart or not (code)
  MaxFaults,            \* bound on crashes and partitions together
  AllowPartition,       \* BOOLEAN: wall actions are enabled
  Synchronous,          \* BOOLEAN: honest nodes that reach each other have the
                        \* same items before the slot ends, and vote and
                        \* forge whenever they should. Needed for L3 and L5
  Isolated,             \* subset of Node; the wall separates Isolated from
                        \* the rest (a partition into two camps)
  VR1ALowerBound,       \* BOOLEAN: VR-1A lower arrival bound (design) or
                        \* no lower bound (code); gap G6
  NeedCertMinRound2,    \* BOOLEAN: certificate inclusion only from round 2
                        \* (code) or not (Agda model)
  CertsFromBlocks,      \* BOOLEAN: a certificate in a received block counts as
                        \* seen (CIP-140, Agda model) or not (code); gap G9
  History               \* BOOLEAN: keep the ever-seen certificate monitor
                        \* behind S3everSeen (gap G4); costs states

\* Relations between the parameters that the design relies on: a cooldown
\* outlasts the healing period (R) and the expiry of certificates (A), and
\* the VR-1A deadline is within the round. The code sets R = A. With A < 3,
\* a certificate can never be included during a cooldown, see NeedCert.
ASSUME K > R /\ K > A /\ Delta < U

\* With too few blocks the chain would stop for no reason.
ASSUME Synchronous => MaxBlock >= MaxSlot + 1 + MaxAdvBlock

Node == 1..N
Adversary == Node \ Honest
Genesis == 0
MaxRound == MaxSlot \div U
BlockId == 1..MaxBlock

\* A certificate is identified by the round and the block it certifies.
\* Its weight (boost) is always B. NoCert is the absent certificate.
NoCert == [round |-> -1, block |-> Genesis]
Cert == [round: 0..MaxRound, block: BlockId]
Vote == [round: 0..MaxRound, voter: Node, block: BlockId]

Leader(s) == (s % N) + 1
Round(s) == s \div U
RoundStart(r) == r * U
Max2(a, b) == IF a >= b THEN a ELSE b

VARIABLES
  slot,         \* the global slot; all nodes share it
  blockInfo,    \* BlockId -> [slot, creator, parent, cert, path];
                \* DOMAIN blockInfo is the set of blocks forged so far
  nextBlock,    \* the next fresh block id
  known,        \* Node -> SUBSET BlockId; each node's block tree,
                \* parent-closed, persisted across restarts
  seenVotes,    \* Node -> SUBSET Vote; at most one vote per (voter, round),
                \* as the VoteDB deduplicates; in memory only.
  seenCerts,    \* Node -> SUBSET Cert; certificates seen since the last
                \* restart; in memory only (gap G4)
  latestSeen,   \* Node -> Cert; the latest certificate seen (max by
                \* round, then block), NoCert if none; in memory only
  latestSeenAt, \* Node -> Slot; when latestSeen was first seen
  crashed,      \* Node -> BOOLEAN
  faults,       \* how many crashes and partitions there were
  wallUp,       \* BOOLEAN; the partition wall
  formedCerts,  \* SUBSET Cert; every certificate formed anywhere (history)
  castHistory,  \* Node -> SUBSET [round, block, ok, s8]; the votes ever cast
                \* by honest nodes with two monitors, never wiped
  everLatest,   \* Node -> Cert; the latest certificate EVER seen (monitor
                \* behind S3everSeen, gap G4); never wiped
  everLatestAt  \* Node -> Slot; when everLatest was first seen

vars == <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
          latestSeen, latestSeenAt, crashed, faults, wallUp, formedCerts,
          castHistory, everLatest, everLatestAt>>

\* Whether an item can travel between f and t.
Reach(f, t) == ~wallUp \/ (f \in Isolated <=> t \in Isolated)

Blocks == DOMAIN blockInfo
SeenCerts(n) == seenCerts[n]
LatestCertSeen(n) == latestSeen[n]
Up == {n \in Honest : ~crashed[n]}

\* The blocks on the path from the genesis to b, including b and, for
\* PathBlocks, Genesis. Every block stores its path, which saves TLC a lot
\* of time. It follows from the parents, so there are no more states.
RealPath(b) == IF b = Genesis THEN {} ELSE blockInfo[b].path
PathBlocks(b) == RealPath(b) \cup {Genesis}

\* The weight of the chain to b with the certificates cs: one per block,
\* plus the boost of every certificate whose block is on the chain.
\* As in the Agda model (chainWeight over allSeenCerts) and in the code
\* (the weight snapshot of the certificate DB).
ChainWeight(cs, b) ==
  LET path == RealPath(b) IN
  Cardinality(path) + B * Cardinality({c \in cs : c.block \in path})

\* Preference between two tips: weight, then tip slot, creator, id.
\* As compareChains/compareTip of the Agda model.
TipLE(cs, b1, b2) ==
  LET w1 == ChainWeight(cs, b1) IN
  LET w2 == ChainWeight(cs, b2) IN
  LET s1 == blockInfo[b1].slot IN
  LET s2 == blockInfo[b2].slot IN
  LET c1 == blockInfo[b1].creator IN
  LET c2 == blockInfo[b2].creator IN
  w1 < w2
    \/ (w1 = w2 /\ (s1 < s2
      \/ (s1 = s2 /\ (c1 < c2 \/ (c1 = c2 /\ b1 <= b2)))))

\* Only the ends of chains can be preferred: every block adds weight.
BestTip(cs, bs) ==
  LET ends == bs \ {blockInfo[b].parent : b \in bs} IN
  IF bs = {} THEN Genesis
  ELSE CHOOSE b \in ends : \A b2 \in ends : TipLE(cs, b2, b)

PrefTip(n) == BestTip(SeenCerts(n), known[n])

TipSlot(n) == IF PrefTip(n) = Genesis THEN 0 ELSE blockInfo[PrefTip(n)].slot

CertLE(c1, c2) ==
  c1.round < c2.round \/ (c1.round = c2.round /\ c1.block <= c2.block)

MaxCert(S) ==
  IF S = {} THEN NoCert ELSE CHOOSE c \in S : \A d \in S : CertLE(d, c)

LatestCertOnChain(n) ==
  MaxCert({blockInfo[x].cert : x \in RealPath(PrefTip(n))} \ {NoCert})

\* The block to vote for: the newest block of the preferred chain that is
\* more than L slots old. Genesis if there is none; nodes never vote for
\* genesis, as in the Agda model (makeVote').
Candidate(n) ==
  LET old == {b \in RealPath(PrefTip(n)) : blockInfo[b].slot + L < slot} IN
  IF old = {} THEN Genesis
  ELSE CHOOSE b \in old : \A b2 \in old :
         blockInfo[b2].slot < blockInfo[b].slot
         \/ (blockInfo[b2].slot = blockInfo[b].slot /\ b2 <= b)

\*-------------------------------------------------------------------------*)
\* Voting rules, after CIP-140 and the Agda model (Voting/Rules.hs).

VR1A(n) ==
  LET c == LatestCertSeen(n) IN
  IF c = NoCert THEN FALSE
  ELSE LET arr == latestSeenAt[n] IN
    c.round = Round(slot) - 1
      /\ arr <= RoundStart(c.round) + Delta
      /\ (~VR1ALowerBound \/ arr >= RoundStart(c.round))

VR1B(n) ==
  LET c == LatestCertSeen(n) IN
  LET cand == Candidate(n) IN
  IF c = NoCert THEN FALSE
  ELSE cand # Genesis /\ c.block \in PathBlocks(cand)

VR2A(n) ==
  LET c == LatestCertSeen(n) IN
  IF c = NoCert THEN TRUE ELSE Round(slot) >= c.round + R

VR2B(n) ==
  LET ref == Max2(Rboot, LatestCertOnChain(n).round) IN
  ref >= 0 /\ Round(slot) >= ref /\ (Round(slot) - ref) % K = 0

VR3(n) ==
  LET cand == Candidate(n) IN
  cand # Genesis /\ slot >= L /\ slot <= blockInfo[cand].slot + Lmax

VoteAllowed(n) == ((VR1A(n) /\ VR1B(n)) \/ (VR2A(n) /\ VR2B(n))) /\ VR3(n)

\*-------------------------------------------------------------------------*)
\* Certificate inclusion in a forged block (Cert/Inclusion.hs, needCert).

NeedCert(n) ==
  LET c == LatestCertSeen(n) IN
  IF c = NoCert THEN NoCert
  ELSE IF (~NeedCertMinRound2 \/ Round(slot) >= 2)
         /\ \A c2 \in SeenCerts(n) : c2.round # Round(slot) - 2
         /\ Round(slot) <= c.round + A
         /\ c.round > LatestCertOnChain(n).round
       THEN c
       ELSE NoCert

\*-------------------------------------------------------------------------*)
\* Quorum and certificate formation, after newQuora of the Agda model:
\* the votes of distinct voters for one (round, block) reach Tau.

SumW(S) == Cardinality(S \cap Honest) + AdvW * Cardinality(S \cap Adversary)

Voters(vs, c) ==
  {v.voter : v \in {w \in vs : w.round = c.round /\ w.block = c.block}}

\* The certificate that the vote v completes among the votes vs, if any.
QuorumCert(vs, v) ==
  LET c == [round |-> v.round, block |-> v.block] IN
  IF SumW(Voters(vs, c)) >= Tau THEN {c} ELSE {}

\* What the adversary has or can make: every certificate that was formed,
\* and those that the votes of honest nodes, all of which it has seen,
\* complete with its own votes, for as many blocks as it likes.
AdversaryCertSet ==
  IF Adversary = {} THEN {}
  ELSE LET own == SumW(Adversary) IN
       LET targets ==
             IF own >= Tau
             THEN [round: 0..Round(slot),
                   block: {b \in Blocks : blockInfo[b].slot <= slot}]
             ELSE UNION {{[round |-> h.round, block |-> h.block] :
                          h \in castHistory[n]} : n \in Honest} IN
       LET voters(c) == {n \in Honest :
             \E h \in castHistory[n] : h.round = c.round /\ h.block = c.block} IN
       formedCerts \cup {c \in targets : SumW(voters(c)) + own >= Tau}

InsertVote(vs, v) ==
  IF \E w \in vs : w.voter = v.voter /\ w.round = v.round
  THEN vs ELSE vs \cup {v}

\* n has the votes vs from now on, and learns the certificates cs. The
\* monitor learns ever. The latest certificate is the maximum by round,
\* then block, and keeps its arrival slot until there is a later one.
Learn(n, vs, cs, ever) ==
  LET latest == MaxCert(cs \cup {latestSeen[n]}) IN
  LET latestEver == MaxCert(ever \cup {everLatest[n]}) IN
  /\ seenVotes' = [seenVotes EXCEPT ![n] = vs]
  /\ seenCerts' = [seenCerts EXCEPT ![n] = @ \cup cs]
  /\ latestSeen' = [latestSeen EXCEPT ![n] = latest]
  /\ latestSeenAt' = [latestSeenAt EXCEPT ![n] =
       IF latest = latestSeen[n] THEN @ ELSE slot]
  /\ everLatest' = [everLatest EXCEPT ![n] = IF History THEN latestEver ELSE @]
  /\ everLatestAt' = [everLatestAt EXCEPT ![n] =
       IF ~History \/ latestEver = everLatest[n] THEN @ ELSE slot]

\* Extend a function with a fresh key. EXCEPT does not extend the domain
\* in TLC, so blockInfo is extended explicitly.
Extend(f, k, v) == [x \in DOMAIN f \cup {k} |-> IF x = k THEN v ELSE f[x]]

\*-------------------------------------------------------------------------*)
\* The monitor behind S3everSeen: would the vote be justified if the node
\* remembered the latest certificate it has ever seen (gap G4 checks the
\* opposite, the code's amnesia after a restart)?

Justified(n, r, b) ==
  LET c == everLatest[n] IN
  LET ref == Max2(Rboot, LatestCertOnChain(n).round) IN
  LET vr2b == ref >= 0 /\ r >= ref /\ (r - ref) % K = 0 IN
  LET vr3 == slot >= L /\ slot <= blockInfo[b].slot + Lmax IN
  IF c = NoCert
  THEN vr2b /\ vr3
  ELSE LET arr == everLatestAt[n] IN
       LET vr1a == c.round = r - 1
                     /\ arr <= RoundStart(c.round) + Delta
                     /\ (~VR1ALowerBound \/ arr >= RoundStart(c.round)) IN
       LET vr1b == c.block \in PathBlocks(b) IN
       LET vr2a == r >= c.round + R IN
       ((vr1a /\ vr1b) \/ (vr2a /\ vr2b)) /\ vr3

\* The monitor behind S8: whatever certificates of earlier rounds exist or
\* can still be made, n keeps the block b on its chain, also if it gets
\* every block there is.
LateSafe(n, b) ==
  LET late == {c \in formedCerts \cup AdversaryCertSet : c.round < Round(slot)} IN
  b \in PathBlocks(BestTip(SeenCerts(n) \cup late, Blocks))

\*-------------------------------------------------------------------------*)
\* Initial state.

Init ==
  /\ slot = 0
  /\ blockInfo = [b \in {} |->
       [slot |-> 0, creator |-> 1, parent |-> Genesis, cert |-> NoCert,
        path |-> {}]]
  /\ nextBlock = 1
  /\ known = [n \in Node |-> {}]
  /\ seenVotes = [n \in Node |-> {}]
  /\ seenCerts = [n \in Node |-> {}]
  /\ latestSeen = [n \in Node |-> NoCert]
  /\ latestSeenAt = [n \in Node |-> 0]
  /\ crashed = [n \in Node |-> FALSE]
  /\ wallUp = FALSE
  /\ faults = 0
  /\ formedCerts = {}
  /\ castHistory = [n \in Node |-> {}]
  /\ everLatest = [n \in Node |-> NoCert]
  /\ everLatestAt = [n \in Node |-> 0]

\*-------------------------------------------------------------------------*)
\* Actions.

\* Time passes. All nodes share the one clock, as in the Agda model.
Tick ==
  /\ slot < MaxSlot
  /\ slot' = slot + 1
  /\ UNCHANGED <<blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, faults, wallUp,
                 formedCerts, castHistory, everLatest, everLatestAt>>

\* An honest node votes in the first slot of a round, if it has not voted
\* in this round yet (its memory of past votes is in memory only, gap G5)
\* and the voting rules pass.
VoteDue(n) ==
  /\ n \in Up
  /\ slot % U = 0
  /\ \A v \in seenVotes[n] : ~(v.voter = n /\ v.round = Round(slot))
  /\ VoteAllowed(n)

CastVote(n) ==
  /\ VoteDue(n)
  /\ LET cand == Candidate(n) IN
     LET v == [round |-> Round(slot), voter |-> n, block |-> cand] IN
     LET vs == InsertVote(seenVotes[n], v) IN
     LET cs == QuorumCert(vs, v) IN
     LET again == ~(VR1A(n) /\ VR1B(n)) /\ Round(slot) > Rboot IN
     /\ Learn(n, vs, cs, cs)
     /\ formedCerts' = formedCerts \cup cs
     /\ castHistory' = [castHistory EXCEPT ![n] = @ \cup
          {[round |-> Round(slot), block |-> cand,
            ok |-> IF History THEN Justified(n, Round(slot), cand) ELSE TRUE,
            s8 |-> IF History /\ again THEN LateSafe(n, cand) ELSE TRUE]}]
     /\ UNCHANGED <<slot, blockInfo, nextBlock, known, crashed, faults, wallUp>>

\* The honest slot leader forges one block per slot on its preferred chain,
\* including the certificate it must include. It cannot forge on a chain
\* whose tip is past the forecast horizon.
ForgeDue(n) ==
  /\ n \in Up
  /\ Leader(slot) = n
  /\ nextBlock <= MaxBlock
  /\ \A b \in Blocks : ~(blockInfo[b].slot = slot /\ blockInfo[b].creator = n)
  /\ slot - TipSlot(n) <= Horizon
  /\ TipSlot(n) < slot \/ PrefTip(n) = Genesis

Forge(n) ==
  /\ ForgeDue(n)
  /\ LET b == nextBlock IN
     /\ blockInfo' = Extend(blockInfo, b,
          [slot |-> slot, creator |-> n, parent |-> PrefTip(n),
           cert |-> NeedCert(n), path |-> RealPath(PrefTip(n)) \cup {b}])
     /\ nextBlock' = nextBlock + 1
     /\ known' = [known EXCEPT ![n] = @ \cup {b}]
     /\ UNCHANGED <<slot, seenVotes, seenCerts, latestSeen, latestSeenAt,
                    crashed, faults, wallUp, formedCerts, castHistory, everLatest,
                    everLatestAt>>

\* A block is valid if its certificate is (property S5 of the verification
\* plan): from a round in [r-A, r] for a block of round r, and newer than
\* the previous certificate on its chain. The code in this repository checks
\* the same, upstream does not (gap G1).
ValidCert(c, s, parent) ==
  /\ c.round <= Round(s)
  /\ c.round >= Round(s) - A
  /\ \A b \in RealPath(parent) : blockInfo[b].cert.round < c.round

\* The adversary forges in the slots it leads, also later on, and as many
\* blocks per slot as it likes, on any block and with any certificate. It
\* gives them to honest nodes when it likes (see GetBlock). Invalid blocks
\* have no effect and are left out.
AdversaryForge(n, s, parent, cert) ==
  /\ n \in Adversary
  /\ s <= slot
  /\ Leader(s) = n
  /\ nextBlock <= MaxBlock
  /\ Cardinality({b \in Blocks : blockInfo[b].creator \in Adversary}) < MaxAdvBlock
  /\ parent \in Blocks \cup {Genesis}
  /\ IF parent = Genesis THEN TRUE ELSE blockInfo[parent].slot < s
  /\ IF cert = NoCert THEN TRUE ELSE ValidCert(cert, s, parent)
  /\ LET info == [slot |-> s, creator |-> n, parent |-> parent, cert |-> cert,
                  path |-> RealPath(parent) \cup {nextBlock}] IN
     /\ \A b \in Blocks : ~(/\ blockInfo[b].slot = s
                            /\ blockInfo[b].creator = n
                            /\ blockInfo[b].parent = parent
                            /\ blockInfo[b].cert = cert)
     /\ blockInfo' = Extend(blockInfo, nextBlock, info)
  /\ nextBlock' = nextBlock + 1
  /\ formedCerts' = formedCerts \cup ({cert} \ {NoCert})
  /\ UNCHANGED <<slot, known, seenVotes, seenCerts, latestSeen, latestSeenAt,
                 crashed, faults, wallUp, castHistory, everLatest, everLatestAt>>

\*-------------------------------------------------------------------------*)
\* Diffusion. An item is new for t if t would take it, and t gets it from
\* an honest node or from the adversary.

NewVote(t, v) ==
  t \in Up /\ \A w \in seenVotes[t] : ~(w.voter = v.voter /\ w.round = v.round)
NewBlock(t, b) ==
  /\ t \in Up
  /\ b \notin known[t]
  /\ blockInfo[b].parent \in known[t] \cup {Genesis}
NewCert(t, c) == t \in Up /\ c \notin seenCerts[t]

Peers(t) == {f \in Up \ {t} : Reach(f, t)}

HonestVotes(t) == {v \in UNION {seenVotes[f] : f \in Peers(t)} : NewVote(t, v)}
HonestCerts(t) == UNION {seenCerts[f] : f \in Peers(t)} \ seenCerts[t]
HonestBlocks(t) == {b \in UNION {known[f] : f \in Peers(t)} : NewBlock(t, b)}

\* The adversary gives certificates, not votes. Its votes matter to an honest
\* node only when they complete a quorum, and then it can give the
\* certificate instead, see AdversaryCertSet. That covers equivocation, vote
\* splitting, and votes that are withheld or late.
AdversaryCerts(t) ==
  IF t \notin Up THEN {}
  ELSE {c \in AdversaryCertSet : NewCert(t, c)}
AdversaryBlocks(t) ==
  IF Adversary = {} THEN {} ELSE {b \in Blocks : NewBlock(t, b)}

\* A vote that completes a quorum makes the certificate at once, as in the
\* vote DB of the code.
GetVote(t, v) ==
  LET vs == InsertVote(seenVotes[t], v) IN
  LET cs == QuorumCert(vs, v) IN
  /\ Learn(t, vs, cs, cs)
  /\ formedCerts' = formedCerts \cup cs
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, crashed, faults, wallUp, castHistory>>

GetCert(t, c) ==
  /\ Learn(t, seenVotes[t], {c}, {c})
  /\ formedCerts' = formedCerts \cup {c}
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, crashed, faults, wallUp, castHistory>>

\* The monitor follows the specification whatever CertsFromBlocks is, so
\* that the S3 invariants also show what gap G9 changes.
GetBlock(t, b) ==
  LET cs == {blockInfo[b].cert} \ {NoCert} IN
  /\ known' = [known EXCEPT ![t] = @ \cup {b}]
  /\ Learn(t, seenVotes[t], IF CertsFromBlocks THEN cs ELSE {}, cs)
  /\ UNCHANGED <<slot, blockInfo, nextBlock, crashed, faults, wallUp, formedCerts, castHistory>>

\*-------------------------------------------------------------------------*)
\* Faults.

\* A crash wipes what the code keeps in memory only: the votes seen and
\* cast (gap G5) and the certificates seen (gap G4). The block tree is on
\* disk and survives. Not all honest nodes can be down at once.
Crash(n) ==
  /\ AllowCrash
  /\ faults < MaxFaults
  /\ n \in Up
  /\ Up # {n}
  /\ crashed' = [crashed EXCEPT ![n] = TRUE]
  /\ faults' = faults + 1
  /\ seenVotes' = [seenVotes EXCEPT ![n] = IF PersistVotes THEN @ ELSE {}]
  /\ seenCerts' = [seenCerts EXCEPT ![n] = IF PersistCerts THEN @ ELSE {}]
  /\ latestSeen' = [latestSeen EXCEPT ![n] = IF PersistCerts THEN @ ELSE NoCert]
  /\ latestSeenAt' = [latestSeenAt EXCEPT ![n] = IF PersistCerts THEN @ ELSE 0]
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, wallUp, formedCerts,
                 castHistory, everLatest, everLatestAt>>

Restart(n) ==
  /\ crashed[n]
  /\ crashed' = [crashed EXCEPT ![n] = FALSE]
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, faults, wallUp, formedCerts,
                 castHistory, everLatest, everLatestAt>>

\* The wall separates Isolated from the rest of the nodes, in both
\* directions. Raising and lowering it models partitions and heals.
RaiseWall ==
  /\ AllowPartition
  /\ faults < MaxFaults
  /\ ~wallUp
  /\ wallUp' = TRUE
  /\ faults' = faults + 1
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, formedCerts,
                 castHistory, everLatest, everLatestAt>>

LowerWall ==
  /\ wallUp
  /\ wallUp' = FALSE
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, faults, formedCerts,
                 castHistory, everLatest, everLatestAt>>

\* Stuttering at the bound, so that reaching MaxSlot is not a deadlock.
Terminate ==
  /\ slot = MaxSlot
  /\ UNCHANGED vars

\* What the adversary and the environment can do at any time.
Disturb ==
  \/ \E t \in Up : \/ \E c \in AdversaryCerts(t) : GetCert(t, c)
                   \/ \E b \in AdversaryBlocks(t) : GetBlock(t, b)
  \/ \E n \in Adversary : \E s \in {x \in 0..slot : Leader(x) = n} : \E p \in Blocks \cup {Genesis} :
       \E c \in AdversaryCertSet \cup {NoCert} : AdversaryForge(n, s, p, c)
  \/ \E n \in Honest : Crash(n) \/ Restart(n)
  \/ RaiseWall
  \/ LowerWall

HonestStep == \E n \in Honest : CastVote(n) \/ Forge(n)

Asynchronous ==
  /\ ~Synchronous
  /\ \/ Tick
     \/ \E t \in Up : \/ \E v \in HonestVotes(t) : GetVote(t, v)
                      \/ \E c \in HonestCerts(t) : GetCert(t, c)
                      \/ \E b \in HonestBlocks(t) : GetBlock(t, b)

\* Honest nodes exchange their items in one fixed order, blocks first, to
\* save states. Votes, new blocks and disturbances can come in between.
Exchange ==
  LET bs == {t \in Up : HonestBlocks(t) # {}} IN
  LET cs == {t \in Up : HonestCerts(t) # {}} IN
  LET vs == {t \in Up : HonestVotes(t) # {}} IN
  IF bs # {} THEN LET t == CHOOSE x \in bs : TRUE IN
                  GetBlock(t, CHOOSE b \in HonestBlocks(t) : TRUE)
  ELSE IF cs # {} THEN LET t == CHOOSE x \in cs : TRUE IN
                       GetCert(t, CHOOSE c \in HonestCerts(t) : TRUE)
  ELSE /\ vs # {}
       /\ LET t == CHOOSE x \in vs : TRUE IN
          GetVote(t, CHOOSE v \in HonestVotes(t) : TRUE)

\* Nothing is left to do for the honest nodes in this slot.
Settled ==
  /\ \A t \in Up : HonestBlocks(t) = {} /\ HonestCerts(t) = {} /\ HonestVotes(t) = {}
  /\ \A n \in Up : ~VoteDue(n) /\ ~ForgeDue(n)

Next ==
  \/ Disturb
  \/ HonestStep
  \/ Asynchronous
  \/ Synchronous /\ Exchange
  \/ Synchronous /\ Settled /\ Tick
  \/ Terminate

Spec == Init /\ [][Next]_vars

\*-------------------------------------------------------------------------*)
\* Properties, with the IDs of docs/peras-verification-plan.md.

\* S1: at most one block is certified per round, across all nodes. Over
\* the certificates ever formed: a crash must not hide a violation.
S1 ==
  \A r \in 0..MaxRound :
    Cardinality({c.block : c \in {d \in formedCerts : d.round = r}}) <= 1

\* S2: an honest pool casts at most one vote per round. castHistory is
\* never wiped, so this catches a second vote after a restart (gap G5).
S2 ==
  \A n \in Honest : \A r \in 0..MaxRound :
    Cardinality({h.block : h \in {x \in castHistory[n] : x.round = r}}) <= 1

\* S3, strengthened: every vote of an honest node is justified by the
\* rules with respect to the latest certificate the node has EVER seen,
\* not only the one in its current memory. A vote that is only justified
\* because a restart made the node forget a certificate (gap G4) breaks
\* this invariant. Meaningful only with History = TRUE.
S3everSeen ==
  \A n \in Honest : \A h \in castHistory[n] : h.ok

\* As S3everSeen, but only votes in a round that has no certificate yet.
\* That leaves out repeated and late votes in a round that is already
\* decided (gap G5, or harmless), and keeps the votes that the healing
\* period should have prevented. TLC checks the state right after the vote,
\* so a certificate that is formed later does not hide it.
S3tooEarly ==
  \A n \in Honest : \A h \in castHistory[n] :
    h.ok \/ \E c \in formedCerts : c.round = h.round

\* No certificate rests only on votes that break the rules (S3everSeen).
\* If it is violated without an adversary, amnesia certified a block before
\* the healing period was over: the harm that gap G4 can do.
S3noEarlyCert ==
  \A c \in formedCerts :
    \E n \in Honest : \E h \in castHistory[n] : h.round = c.round /\ h.ok

\* S5: a certificate in a block that an honest node has is formed, from a
\* round in [r-A, r], and newer than the previous one on the chain.
S5 ==
  \A n \in Honest : \A b \in known[n] :
    LET info == blockInfo[b] IN
    info.cert = NoCert
      \/ (info.cert \in formedCerts /\ ValidCert(info.cert, info.slot, info.parent))

\* S8: when a node votes again after a cooldown (VR-2, later than the
\* bootstrap round), no certificate of an earlier round can take the block off
\* its chain, see LateSafe. Meaningful only with History = TRUE.
S8 ==
  \A n \in Honest : \A h \in castHistory[n] : h.s8

\* L3, bounded: a cooldown does not last longer than MaxCooldown rounds.
\* Needs Synchronous = TRUE and an honest quorum.
L3bounded ==
  LET last == MaxCert(formedCerts).round IN
  Round(slot) <= Max2(last, Rboot) + MaxCooldown

\* L5, bounded: Peras does not halt a chain that Praos would extend. It is
\* violated if the tip of every honest node is past the forecast horizon,
\* while the longest chain of one of them, without boosts, is not. Needs
\* Synchronous = TRUE.
L5notHalted ==
  LET alive(b) == b # Genesis /\ slot - blockInfo[b].slot <= Horizon IN
  (Settled /\ ~wallUp /\ Up = Honest) =>
    ((\E n \in Honest : alive(BestTip({}, known[n])))
      => \E n \in Honest : alive(PrefTip(n)))

\* A state constraint for halt-l5.cfg, not a property. It leads the search to
\* the scenario seen on a testnet: Isolated is cut off, the other side makes
\* certificates and then goes down, and comes back late.
CertifiedSideDown ==
  /\ slot > 0 => faults > 0
  /\ slot < 4 => Up = Honest
  /\ slot \in 5..10 => wallUp /\ Up = Isolated

\* A state constraint for the late-cert configurations: a partition in the
\* first two rounds, long enough that both sides make their own chain and
\* one of them votes. At least R rounds are left to heal until the first
\* vote after the cooldown, in round 5.
HealedEarly ==
  /\ slot \in 1..3 => wallUp
  /\ slot > 4 => ~wallUp

\* A state constraint for the cooldown configurations. It drops the states
\* from which L3bounded cannot be violated before MaxSlot. That hides no
\* violation of L3bounded, as formedCerts only grows.
CooldownCanBeTooLong ==
  Max2(MaxCert(formedCerts).round, Rboot) + MaxCooldown < MaxRound

\* Not a property, but a check that a configuration is not too small: TLC
\* has to find a violation. An honest node votes after a cooldown, that is,
\* some round had a certificate and the one before the vote has none.
NoVoteAfterCooldown ==
  \A n \in Honest : \A h \in castHistory[n] :
    ~ (/\ \E c \in formedCerts : c.round < h.round
       /\ \A c \in formedCerts : c.round # h.round - 1)

\* Sanity invariants.
ParentClosed ==
  \A n \in Node : \A b \in known[n] :
    blockInfo[b].parent = Genesis \/ blockInfo[b].parent \in known[n]

TypeOK ==
  /\ slot \in 0..MaxSlot
  /\ faults \in 0..MaxFaults
  /\ nextBlock \in 1..MaxBlock + 1
  /\ DOMAIN blockInfo \subseteq BlockId
  /\ \A b \in Blocks :
       blockInfo[b] \in [slot: 0..MaxSlot, creator: Node,
                         parent: BlockId \cup {Genesis},
                         cert: Cert \cup {NoCert},
                         path: SUBSET BlockId]
  /\ \A n \in Node :
       /\ known[n] \subseteq BlockId
       /\ seenVotes[n] \subseteq Vote
       /\ seenCerts[n] \subseteq Cert
       /\ latestSeen[n] \in Cert \cup {NoCert}
       /\ latestSeenAt[n] \in 0..MaxSlot
       /\ crashed[n] \in BOOLEAN
       /\ castHistory[n] \subseteq [round: 0..MaxRound, block: BlockId,
                                     ok: BOOLEAN, s8: BOOLEAN]
       /\ everLatest[n] \in Cert \cup {NoCert}
       /\ everLatestAt[n] \in 0..MaxSlot
  /\ formedCerts \subseteq Cert
  /\ wallUp \in BOOLEAN

=============================================================================
