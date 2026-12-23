# M1.4 Annex 1: graceful termination and explicit idleness of ObjectDiffusion.
#
# In the vanilla scenario, pool2 (node1) holds half of the stake and relay1,
# relay2 are node7, node8. Setting a node's hotValency to 0 and sending it
# SIGHUP makes its governor demote all its peers, which terminates their
# ObjectDiffusion clients with MsgDone.
let { Script, .. } = import "../schemas/script.ncl" in
let Done = fun proto => { ns = "Peras\\.%{proto}\\.Remote\\.Send\\.Done$" } in
let Terminate = fun proto => {
  ns = "Peras\\.%{proto}\\.Inbound\\.TraceObjectDiffusionInboundRecvControlMessage$",
  where = { "data.payload" = "Terminate" },
} in
{
  name = "objectdiffusion-termination",
  description = "ObjectDiffusion clients terminate gracefully, also from an idle server",
  scenario = "vanilla",
  steps = [
    { echo = "Waiting for vote traffic" },
    { expect = { present = { ns = "Peras.Vote.Remote.Send.ReplyObjects$" }, within = 360 } },
    { expect = { absent = { ns = "Remote\\.(Send|Receive)\\.Done$|OutboundTerminated$" } } },

    # Phase 1: pool2 demotes its 7 peers: 7 cert clients and 7 vote clients
    # receive Terminate and send MsgDone.
    { set_topology = { node = "pool2", set = { "localRoots.0.hotValency" = 0 } }, mark = "t1" },
    { expect = { on = "pool2", since = "t1", until = "t1+20",
                 count = { event = Terminate "Cert", min = 7, max = 7 } } },
    { expect = { on = "pool2", since = "t1", until = "t1+20",
                 count = { event = Terminate "Vote", min = 7, max = 7 } } },
    { expect = { on = "pool2", since = "t1", until = "t1+20",
                 count = { event = Done "Cert", min = 7, max = 7 } } },
    { expect = { on = "pool2", since = "t1", until = "t1+20",
                 count = { event = Done "Vote", min = 7, max = 7 } } },
    # Each other node sees one MsgDone per mini-protocol (more if its own
    # governor demotes pool2 within the window).
    { expect = { on = { except = ["pool2"] }, since = "t1", until = "t1+20",
                 count = { event = { ns = "Peras\\.(Cert|Vote)\\.Remote\\.Receive\\.Done$", peer = "pool2" }, min = 2 } } },
    { expect = { on = { except = ["pool2"] }, since = "t1", until = "t1+20",
                 count = { event = { ns = "Peras\\.(Cert|Vote)\\.Outbound\\.TraceObjectDiffusionOutboundTerminated$", peer = "pool2" }, min = 2 } } },

    # Phase 2: certificate diffusion goes idle once there is no quorum, and
    # servers hand the turn back with MsgServerIdle every 20 s. pool2 holds half
    # of the stake, but demoting its peers is not enough: the other nodes keep
    # their own connections to pool2 and still receive its votes. So stop it.
    { stop = "pool2", mark = "pool2_stopped" },
    { echo = "Waiting for certificate diffusion to go idle" },
    { expect = { on = "relay1", since = "pool2_stopped+25", within = 120,
                 present = { ns = "Peras.Cert.Inbound.TraceObjectDiffusionInboundServerIdle" } } },
    { set_topology = { node = "relay1", set = { "localRoots.0.hotValency" = 0 } }, mark = "t2" },
    # relay1's cert client towards relay2 is waiting for the server
    # (MsgAwaitReply) and can only terminate at the next MsgServerIdle.
    { expect = { on = "relay1", since = "t2-30", until = "t2+25",
                 sequence = [
                   { ns = "Peras.Cert.Remote.Send.RequestObjectIds", peer = "relay2" },
                   { ns = "Peras.Cert.Remote.Receive.AwaitReply", peer = "relay2" },
                   { ns = "Peras.Cert.Remote.Receive.ServerIdle", peer = "relay2" },
                   Terminate "Cert" & { peer = "relay2" },
                   Done "Cert" & { peer = "relay2" },
                 ] } },
    { expect = { on = "relay2", since = "t2", until = "t2+25",
                 sequence = [
                   { ns = "Peras.Cert.Remote.Receive.Done", peer = "relay1" },
                   { ns = "Peras.Cert.Outbound.TraceObjectDiffusionOutboundTerminated", peer = "relay1" },
                 ] } },
  ],
} | Script
