# System::InvAndConf docs

How System::InvAndConf fits together, why it's built the way it is,
and how to extend and test it. For what a given module takes and
returns, see its POD.

- [overview.md](overview.md) :: The glossary, how collecting and
  changing flow, how backends are picked, how options are passed, and
  the design choices behind it.
- [plan-and-apply.md](plan-and-apply.md) :: What a plan holds, the kinds
  of steps, how groups, `needs`, checks, and timeouts decide what runs,
  and how units depend on each other.
- [writing-an-area.md](writing-an-area.md) :: Building an area in
  another distro: the entry point, parts, backends, a config unit, and
  registering it.
- [testing.md](testing.md) :: Fake roots, replacing commands, planning
  from made-up facts, the shape checks, and fixtures.
- [support-matrix.md](support-matrix.md) :: What each part runs on, the
  tools it uses, and what needs root.

A small working area is in
[example/System-InvAndConf-Motd](../example/System-InvAndConf-Motd).
