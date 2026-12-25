package kit

/**
 * The miniature that stands for somebody on the map, in the place of their initial.
 * The numbers travel in the messages: they never change, and new ones go at the end.
 */
enum class Figure(val number: Int) {
    ARCHMAGE(1), RANGER(2), DWARF(3), DRAGON(4), KNIGHT(5), MECH(6), ASTRONAUT(7), XENO(8), HORROR(9), HACKER(10),
    VIGILANTE(11), RONIN(12);

    companion object {
        fun of(number: Int): Figure? = entries.firstOrNull { it.number == number }
    }
}
