/// The miniature that stands for somebody on the map, in the place of their initial.
/// The numbers travel in the messages: they never change, and new ones go at the end.
public enum Figure: UInt8, CaseIterable, Sendable {
    case archmage = 1, ranger, dwarf, dragon, knight, mech, astronaut, xeno, horror, hacker, vigilante, ronin
}
