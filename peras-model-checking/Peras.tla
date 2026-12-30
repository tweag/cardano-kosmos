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
        chain, and from a round in [r-A, r] (invariant S5, honest nodes
        only; the adversary can forge bad blocks when AllowAdversaryBlocks
        is TRUE).
  - L3, L5, S8: not checked yet, see README.md ("Next steps").

  Abstractions, to keep the state space finite and small:
  - one global slot, shared by all nodes, as in the Agda model;
  - blocks are identified by numbers; signatures and hashes are abstracted
    away (the adversary cannot forge signatures or certificates);
  - a node stores the certificates it has seen as a set, plus the latest
    one with its arrival slot, as the code's certificate DB does;
  - messages travel over FIFO channels, one per ordered pair of nodes:
    they can be delayed and reordered across channels, but not within
    one channel; withholding is never sending; duplication is a no-op
    in this model (votes deduplicate per seat and round, certificates
    and blocks are sets), so it is not modeled;
  - blocks diffuse one at a time; a block whose parent is not known yet
    waits at the head of its channel, an invalid block is dropped;
  - received certificates are not gossiped again; certificates also spread
    inside blocks;
  - the partition is a wall between the nodes in Isolated and the rest;
    messages queue up on blocked channels and flow after a heal.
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
  Horizon,              \* forecast horizon, in slots; a node cannot forge
                        \* on a chain whose tip is older than this
  AllowCrash,           \* BOOLEAN: crash and restart actions are enabled
  AllowPartition,       \* BOOLEAN: wall actions are enabled
  AllowAdversaryBlocks, \* BOOLEAN: the adversary may forge arbitrary blocks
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

Weight(n) == IF n \in Adversary THEN AdvW ELSE 1
Leader(s) == (s % N) + 1
Round(s) == s \div U
RoundStart(r) == r * U
Max2(a, b) == IF a >= b THEN a ELSE b

\* A message is a record with a type and a body; the sender and the
\* recipient are the channel indices, not fields of the message.
Msg == [type: {"vote", "cert", "block"}, body: Vote \cup Cert \cup BlockId]

\* Append a message to the channels from f to every other node.
Broadcast(chan, f, msg) ==
  [g \in Node |-> [t \in Node |->
    IF g = f /\ t # f THEN Append(chan[g][t], msg) ELSE chan[g][t]]]

\* Append a message to the single channel from f to t.
SendTo(chan, f, t, msg) ==
  [chan EXCEPT ![f] = [chan[f] EXCEPT ![t] = Append(@, msg)]]

\* Remove the head of the channel from f to m.
Pop(chan, f, m) ==
  [chan EXCEPT ![f] = [chan[f] EXCEPT ![m] = Tail(@)]]

VARIABLES
  slot,         \* the global slot; all nodes share it
  blockInfo,    \* BlockId -> [slot, creator, parent, cert];
                \* DOMAIN blockInfo is the set of blocks forged so far
  nextBlock,    \* the next fresh block id
  known,        \* Node -> SUBSET BlockId; each node's block tree,
                \* parent-closed, persisted across restarts
  seenVotes,    \* Node -> SUBSET Vote; at most one vote per (voter, round),
                \* as the VoteDB deduplicates; in memory only.
                \* A node's own votes are the ones it cast itself.
  seenCerts,    \* Node -> SUBSET Cert; certificates seen since the last
                \* restart; in memory only (gap G4)
  latestSeen,   \* Node -> Cert; the latest certificate seen (max by
                \* round, then block), NoCert if none; in memory only
  latestSeenAt, \* Node -> Slot; when latestSeen was first seen
  crashed,      \* Node -> BOOLEAN
  chan,         \* Node -> Node -> Seq(Msg); FIFO channels, one per
                \* ordered pair; chan[f][m] holds the messages from f
                \* not yet delivered to m
  wallUp,       \* BOOLEAN; the partition wall
  formedCerts,  \* SUBSET Cert; every certificate formed anywhere (history)
  castHistory,  \* Node -> SUBSET [round, block, ok]; monitor, never wiped
  everLatest,   \* Node -> Cert; the latest certificate EVER seen (monitor
                \* behind S3everSeen, gap G4); never wiped
  everLatestAt  \* Node -> Slot; when everLatest was first seen

vars == <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
          latestSeen, latestSeenAt, crashed, chan, wallUp, formedCerts,
          castHistory, everLatest, everLatestAt>>

\* Whether a message can travel from f to t: the wall blocks the channels
\* between Isolated and the rest, in both directions.
CanDeliver(f, t) == ~wallUp \/ (f \in Isolated <=> t \in Isolated)

\* The messages from f that are not yet delivered to t.
InTransit(f, t) == {chan[f][t][i] : i \in 1..Len(chan[f][t])}

Blocks == DOMAIN blockInfo
SeenCerts(n) == seenCerts[n]
LatestCertSeen(n) == latestSeen[n]

\* The blocks on the path from the genesis to b, including b and Genesis.
RECURSIVE PathBlocks(_)
PathBlocks(b) ==
  IF b = Genesis THEN {Genesis} ELSE {b} \cup PathBlocks(blockInfo[b].parent)

RealPath(b) == PathBlocks(b) \ {Genesis}

\* The weight of the chain to b, as seen by n: one per block, plus the
\* boost of every certificate seen by n whose block is on the chain.
\* As in the Agda model (chainWeight over allSeenCerts) and in the code
\* (the weight snapshot of the certificate DB).
ChainWeight(n, b) ==
  Cardinality(RealPath(b))
    + B * Cardinality({c \in SeenCerts(n) : c.block \in RealPath(b)})

\* Preference between two tips: weight, then tip slot, creator, id.
\* As compareChains/compareTip of the Agda model.
TipLE(n, b1, b2) ==
  LET w1 == ChainWeight(n, b1) IN
  LET w2 == ChainWeight(n, b2) IN
  LET s1 == blockInfo[b1].slot IN
  LET s2 == blockInfo[b2].slot IN
  LET c1 == blockInfo[b1].creator IN
  LET c2 == blockInfo[b2].creator IN
  w1 < w2
    \/ (w1 = w2 /\ (s1 < s2
      \/ (s1 = s2 /\ (c1 < c2 \/ (c1 = c2 /\ b1 <= b2)))))

PrefTip(n) ==
  IF known[n] = {} THEN Genesis
  ELSE CHOOSE b \in known[n] : \A b2 \in known[n] : TipLE(n, b2, b)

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

RECURSIVE SetSumW(_)
SetSumW(S) ==
  IF S = {} THEN 0
  ELSE LET x == CHOOSE y \in S : TRUE IN Weight(x) + SetSumW(S \ {x})

Quorum(n, c) ==
  SetSumW({v.voter : v \in {w \in seenVotes[n] :
             w.round = c.round /\ w.block = c.block}}) >= Tau

Formable(n) ==
  {c \in Cert : c.round <= Round(slot) /\ Quorum(n, c) /\ c \notin SeenCerts(n)}

InsertVote(vs, v) ==
  IF \E w \in vs : w.voter = v.voter /\ w.round = v.round
  THEN vs ELSE vs \cup {v}

\* The new latest certificate after seeing c: the maximum by round, then
\* block, keeping the arrival slot of the previous latest otherwise.
NewLatest(latest, c) ==
  IF latest # c /\ CertLE(latest, c) THEN c ELSE latest
NewLatestAt(latest, latestAt, c) ==
  IF latest # c /\ CertLE(latest, c) THEN slot ELSE latestAt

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

\*-------------------------------------------------------------------------*)
\* Initial state.

Init ==
  /\ slot = 0
  /\ blockInfo = [b \in {} |->
       [slot |-> 0, creator |-> 1, parent |-> Genesis, cert |-> NoCert]]
  /\ nextBlock = 1
  /\ known = [n \in Node |-> {}]
  /\ seenVotes = [n \in Node |-> {}]
  /\ seenCerts = [n \in Node |-> {}]
  /\ latestSeen = [n \in Node |-> NoCert]
  /\ latestSeenAt = [n \in Node |-> 0]
  /\ crashed = [n \in Node |-> FALSE]
  /\ chan = [f \in Node |-> [t \in Node |-> <<>>]]
  /\ wallUp = FALSE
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
                 latestSeen, latestSeenAt, crashed, chan, wallUp,
                 formedCerts, castHistory, everLatest, everLatestAt>>

\* An honest node votes in the first slot of a round, if it has not voted
\* in this round yet (its memory of past votes is in memory only, gap G5)
\* and the voting rules pass.
CastVote(n) ==
  /\ n \in Honest
  /\ ~crashed[n]
  /\ slot % U = 0
  /\ \A v \in seenVotes[n] : ~(v.voter = n /\ v.round = Round(slot))
  /\ VoteAllowed(n)
  /\ Candidate(n) # Genesis
  /\ LET cand == Candidate(n) IN
     LET v == [round |-> Round(slot), voter |-> n, block |-> cand] IN
     /\ seenVotes' = [seenVotes EXCEPT ![n] = InsertVote(@, v)]
     /\ castHistory' = [castHistory EXCEPT ![n] = @ \cup
          {[round |-> Round(slot), block |-> cand,
            ok |-> IF History THEN Justified(n, Round(slot), cand) ELSE TRUE]}]
     /\ chan' = Broadcast(chan, n, [type |-> "vote", body |-> v])
     /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenCerts,
                    latestSeen, latestSeenAt, crashed, wallUp, formedCerts,
                    everLatest, everLatestAt>>

\* The adversary votes for any block it knows, in any past or current
\* round, at any time: equivocation, vote splitting (selective delivery)
\* and withholding (never sending) are all expressible. It does not send a
\* vote that the recipient would ignore because one of the same round is
\* there or on its way. Without this, the channels grow without bound.
AdversaryVote(n, r, b, t) ==
  /\ n \in Adversary
  /\ ~crashed[n]
  /\ r \in 0..Round(slot)
  /\ b \in known[n]
  /\ t \in Node \ {n}
  /\ \A w \in seenVotes[t] : ~(w.voter = n /\ w.round = r)
  /\ \A m \in InTransit(n, t) : ~(m.type = "vote" /\ m.body.round = r)
  /\ LET v == [round |-> r, voter |-> n, block |-> b] IN
     /\ seenVotes' = [seenVotes EXCEPT ![n] = InsertVote(@, v)]
     /\ chan' = SendTo(chan, n, t, [type |-> "vote", body |-> v])
     /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenCerts,
                    latestSeen, latestSeenAt, crashed, wallUp, formedCerts,
                    castHistory, everLatest, everLatestAt>>

\* A node forms a certificate when its seen votes reach a quorum.
\* An honest node diffuses it at once; the adversary diffuses it only
\* when it chooses (SendCert), so it can withhold a certificate and
\* release it late.
FormCert(n, c) ==
  /\ ~crashed[n]
  /\ c \in Formable(n)
  /\ seenCerts' = [seenCerts EXCEPT ![n] = @ \cup {c}]
  /\ latestSeen' = [latestSeen EXCEPT ![n] = NewLatest(@, c)]
  /\ latestSeenAt' = [latestSeenAt EXCEPT ![n] =
       NewLatestAt(latestSeen[n], @, c)]
  /\ everLatest' = [everLatest EXCEPT ![n] =
       IF History THEN NewLatest(@, c) ELSE @]
  /\ everLatestAt' = [everLatestAt EXCEPT ![n] =
       IF History THEN NewLatestAt(everLatest[n], @, c) ELSE @]
  /\ formedCerts' = formedCerts \cup {c}
  /\ chan' = IF n \in Honest
              THEN Broadcast(chan, n, [type |-> "cert", body |-> c])
              ELSE chan
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes,
                 crashed, wallUp, castHistory>>

SendCert(n, c, t) ==
  /\ n \in Adversary
  /\ ~crashed[n]
  /\ c \in SeenCerts(n)
  /\ t \in Node \ {n}
  /\ c \notin seenCerts[t]
  /\ [type |-> "cert", body |-> c] \notin InTransit(n, t)
  /\ chan' = SendTo(chan, n, t, [type |-> "cert", body |-> c])
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, wallUp, formedCerts,
                 castHistory, everLatest, everLatestAt>>

\* An honest slot leader forges one block per slot on its preferred chain,
\* including the certificate it must include, and broadcasts the block.
\* It cannot forge on a chain whose tip is past the forecast horizon.
Forge(n) ==
  /\ n \in Honest
  /\ ~crashed[n]
  /\ Leader(slot) = n
  /\ nextBlock <= MaxBlock
  /\ \A b \in Blocks : ~(blockInfo[b].slot = slot /\ blockInfo[b].creator = n)
  /\ slot - TipSlot(n) <= Horizon
  /\ LET parent == PrefTip(n) IN
     LET cert == NeedCert(n) IN
     LET b == nextBlock IN
     /\ blockInfo' = Extend(blockInfo, b,
          [slot |-> slot, creator |-> n, parent |-> parent, cert |-> cert])
     /\ nextBlock' = nextBlock + 1
     /\ known' = [known EXCEPT ![n] = @ \cup {b}]
     /\ chan' = Broadcast(chan, n, [type |-> "block", body |-> b])
     /\ UNCHANGED <<slot, seenVotes, seenCerts, latestSeen, latestSeenAt,
                    crashed, wallUp, formedCerts, castHistory, everLatest,
                    everLatestAt>>

\* The adversary forges blocks on any chain it knows, with any certificate
\* it has seen, and chooses when to announce them (SendBlock).
ForgeBad(n, parent, cert) ==
  /\ AllowAdversaryBlocks
  /\ n \in Adversary
  /\ ~crashed[n]
  /\ nextBlock <= MaxBlock
  /\ parent \in known[n] \cup {Genesis}
  /\ cert \in SeenCerts(n) \cup {NoCert}
  /\ LET b == nextBlock IN
     /\ blockInfo' = Extend(blockInfo, b,
          [slot |-> slot, creator |-> n, parent |-> parent, cert |-> cert])
     /\ nextBlock' = nextBlock + 1
     /\ known' = [known EXCEPT ![n] = @ \cup {b}]
     /\ UNCHANGED <<slot, seenVotes, seenCerts, latestSeen, latestSeenAt,
                    crashed, chan, wallUp, formedCerts, castHistory,
                    everLatest, everLatestAt>>

SendBlock(n, b, t) ==
  /\ AllowAdversaryBlocks
  /\ n \in Adversary
  /\ ~crashed[n]
  /\ b \in known[n]
  /\ t \in Node \ {n}
  /\ b \notin known[t]
  /\ [type |-> "block", body |-> b] \notin InTransit(n, t)
  /\ chan' = SendTo(chan, n, t, [type |-> "block", body |-> b])
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, wallUp, formedCerts,
                 castHistory, everLatest, everLatestAt>>

\*-------------------------------------------------------------------------*)
\* Delivery. Each channel is FIFO: only its head can be delivered, so
\* messages are delayed arbitrarily and reordered across channels, but
\* not within one channel. Delivery pops the head; applying a message is
\* idempotent (votes deduplicate, certificates and blocks are sets), so
\* no novelty guards are needed. A block whose parent is not known yet
\* stays at the head until the parent arrives; an invalid block is
\* popped and dropped.

DeliverVote(f, m) ==
  /\ ~crashed[m]
  /\ f # m
  /\ chan[f][m] # <<>>
  /\ Head(chan[f][m]).type = "vote"
  /\ CanDeliver(f, m)
  /\ LET v == Head(chan[f][m]).body IN
     /\ seenVotes' = [seenVotes EXCEPT ![m] = InsertVote(@, v)]
     /\ chan' = Pop(chan, f, m)
     /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenCerts,
                    latestSeen, latestSeenAt, crashed, wallUp, formedCerts,
                    castHistory, everLatest, everLatestAt>>

DeliverCert(f, m) ==
  /\ ~crashed[m]
  /\ f # m
  /\ chan[f][m] # <<>>
  /\ Head(chan[f][m]).type = "cert"
  /\ CanDeliver(f, m)
  /\ LET c == Head(chan[f][m]).body IN
     /\ seenCerts' = [seenCerts EXCEPT ![m] = @ \cup {c}]
     /\ latestSeen' = [latestSeen EXCEPT ![m] = NewLatest(@, c)]
     /\ latestSeenAt' = [latestSeenAt EXCEPT ![m] =
          NewLatestAt(latestSeen[m], @, c)]
     /\ everLatest' = [everLatest EXCEPT ![m] =
          IF History THEN NewLatest(@, c) ELSE @]
     /\ everLatestAt' = [everLatestAt EXCEPT ![m] =
          IF History THEN NewLatestAt(everLatest[m], @, c) ELSE @]
     /\ chan' = Pop(chan, f, m)
     /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes,
                    crashed, wallUp, formedCerts, castHistory>>

\* A received block must be well formed and its certificate valid
\* (property S5 of the verification plan): formed, from a round in
\* [r-A, r] for a block of round r, and newer than the previous
\* certificate on its chain. The code in this repository checks the same,
\* upstream does not (gap G1). A block is accepted only
\* when its parent is already known, as in real block diffusion.
ValidBlock(b) ==
  LET info == blockInfo[b] IN
  LET c == info.cert IN
  LET p == info.parent IN
  /\ b \in Blocks
  /\ info.slot <= slot
  /\ IF p = Genesis THEN TRUE ELSE blockInfo[p].slot < info.slot
  /\ c = NoCert \/ (
       c \in formedCerts
       /\ c.round <= Round(info.slot)
       /\ c.round >= Round(info.slot) - A
       /\ \A b2 \in RealPath(p) :
            blockInfo[b2].cert = NoCert
            \/ blockInfo[b2].cert.round < c.round)

DeliverBlock(f, m) ==
  /\ ~crashed[m]
  /\ f # m
  /\ chan[f][m] # <<>>
  /\ Head(chan[f][m]).type = "block"
  /\ CanDeliver(f, m)
  /\ LET b == Head(chan[f][m]).body IN
     /\ b \in Blocks
     /\ LET valid == ValidBlock(b) IN
        LET parentKnown == blockInfo[b].parent = Genesis
                            \/ blockInfo[b].parent \in known[m] IN
        /\ (valid => parentKnown)
        /\ chan' = Pop(chan, f, m)
        /\ known' = IF valid THEN [known EXCEPT ![m] = @ \cup {b}] ELSE known
        /\ IF valid /\ blockInfo[b].cert # NoCert /\ CertsFromBlocks
           THEN /\ seenCerts' = [seenCerts EXCEPT ![m] =
                    @ \cup {blockInfo[b].cert}]
                /\ latestSeen' = [latestSeen EXCEPT ![m] =
                     NewLatest(@, blockInfo[b].cert)]
                /\ latestSeenAt' = [latestSeenAt EXCEPT ![m] =
                     NewLatestAt(latestSeen[m], @, blockInfo[b].cert)]
           ELSE UNCHANGED <<seenCerts, latestSeen, latestSeenAt>>
        \* The monitor follows the specification whatever CertsFromBlocks is,
        \* so that S3everSeen also shows what gap G9 changes.
        /\ IF valid /\ blockInfo[b].cert # NoCert
           THEN /\ everLatest' = [everLatest EXCEPT ![m] =
                     IF History THEN NewLatest(@, blockInfo[b].cert) ELSE @]
                /\ everLatestAt' = [everLatestAt EXCEPT ![m] =
                     IF History THEN NewLatestAt(everLatest[m], @,
                       blockInfo[b].cert) ELSE @]
           ELSE UNCHANGED <<everLatest, everLatestAt>>
        /\ UNCHANGED <<slot, blockInfo, nextBlock, seenVotes,
                       crashed, wallUp, formedCerts, castHistory>>

\*-------------------------------------------------------------------------*)
\* Faults.

\* A crash wipes what the code keeps in memory only: the votes seen and
\* cast (gap G5) and the certificates seen (gap G4). The block tree is on
\* disk and survives. Not all honest nodes can be down at once.
Crash(n) ==
  /\ AllowCrash
  /\ ~crashed[n]
  /\ \E m \in Honest \ {n} : ~crashed[m]
  /\ crashed' = [crashed EXCEPT ![n] = TRUE]
  /\ seenVotes' = [seenVotes EXCEPT ![n] = {}]
  /\ seenCerts' = [seenCerts EXCEPT ![n] = {}]
  /\ latestSeen' = [latestSeen EXCEPT ![n] = NoCert]
  /\ latestSeenAt' = [latestSeenAt EXCEPT ![n] = 0]
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, chan, wallUp,
                 formedCerts, castHistory, everLatest, everLatestAt>>

Restart(n) ==
  /\ AllowCrash
  /\ crashed[n]
  /\ crashed' = [crashed EXCEPT ![n] = FALSE]
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, chan, wallUp, formedCerts,
                 castHistory, everLatest, everLatestAt>>

\* The wall separates Isolated from the rest of the nodes, in both
\* directions. Raising and lowering it models partitions and heals.
RaiseWall ==
  /\ AllowPartition
  /\ ~wallUp
  /\ wallUp' = TRUE
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, chan, formedCerts,
                 castHistory, everLatest, everLatestAt>>

LowerWall ==
  /\ AllowPartition
  /\ wallUp
  /\ wallUp' = FALSE
  /\ UNCHANGED <<slot, blockInfo, nextBlock, known, seenVotes, seenCerts,
                 latestSeen, latestSeenAt, crashed, chan, formedCerts,
                 castHistory, everLatest, everLatestAt>>

\* Stuttering at the bound, so that reaching MaxSlot is not a deadlock.
Terminate ==
  /\ slot = MaxSlot
  /\ UNCHANGED vars

Next ==
  \/ Tick
  \/ \E n \in Honest : CastVote(n)
  \/ \E n \in Adversary : \E r \in 0..MaxRound : \E b \in BlockId :
       \E t \in Node : AdversaryVote(n, r, b, t)
  \/ \E n \in Node : \E c \in Cert : FormCert(n, c)
  \/ \E n \in Adversary : \E c \in Cert : \E t \in Node : SendCert(n, c, t)
  \/ \E n \in Honest : Forge(n)
  \/ \E n \in Adversary : \E p \in BlockId \cup {Genesis} :
       \E c \in Cert \cup {NoCert} : ForgeBad(n, p, c)
  \/ \E n \in Adversary : \E b \in BlockId : \E t \in Node :
       SendBlock(n, b, t)
  \/ \E f \in Node : \E m \in Node : DeliverVote(f, m)
  \/ \E f \in Node : \E m \in Node : DeliverCert(f, m)
  \/ \E f \in Node : \E m \in Node : DeliverBlock(f, m)
  \/ \E n \in Node : Crash(n)
  \/ \E n \in Node : Restart(n)
  \/ RaiseWall
  \/ LowerWall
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

\* S5: a certificate in a block of an honest node is formed, from a round
\* in [r-A, r], and newer than the previous certificate on the chain.
S5 ==
  \A n \in Honest : \A b \in known[n] :
    LET c == blockInfo[b].cert IN
    c = NoCert \/ (
      c \in formedCerts
      /\ c.round <= Round(blockInfo[b].slot)
      /\ c.round >= Round(blockInfo[b].slot) - A
      /\ \A b2 \in RealPath(b) \ {b} :
           blockInfo[b2].cert = NoCert
           \/ blockInfo[b2].cert.round < c.round)

\* L5, bounded: no honest node sits on a chain whose tip is past the
\* forecast horizon, where it could never forge again. Checked only in
\* configurations without crashes; see README.md.
L5Halt ==
  \A n \in Honest : ~crashed[n] => slot - TipSlot(n) <= Horizon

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
  /\ nextBlock \in 1..MaxBlock + 1
  /\ DOMAIN blockInfo \subseteq BlockId
  /\ \A b \in Blocks :
       blockInfo[b] \in [slot: 0..MaxSlot, creator: Node,
                         parent: BlockId \cup {Genesis},
                         cert: Cert \cup {NoCert}]
  /\ \A n \in Node :
       /\ known[n] \subseteq BlockId
       /\ seenVotes[n] \subseteq Vote
       /\ seenCerts[n] \subseteq Cert
       /\ latestSeen[n] \in Cert \cup {NoCert}
       /\ latestSeenAt[n] \in 0..MaxSlot
       /\ crashed[n] \in BOOLEAN
       /\ castHistory[n] \subseteq [round: 0..MaxRound, block: BlockId,
                                     ok: BOOLEAN]
       /\ everLatest[n] \in Cert \cup {NoCert}
       /\ everLatestAt[n] \in 0..MaxSlot
  /\ formedCerts \subseteq Cert
  /\ wallUp \in BOOLEAN
  /\ \A f \in Node : \A t \in Node : \A i \in 1..Len(chan[f][t]) :
       LET msg == chan[f][t][i] IN
       /\ msg.type \in {"vote", "cert", "block"}
       /\ CASE msg.type = "vote" -> msg.body \in Vote
            [] msg.type = "cert" -> msg.body \in Cert
            [] msg.type = "block" -> msg.body \in BlockId

=============================================================================
