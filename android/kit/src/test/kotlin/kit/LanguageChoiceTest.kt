package kit

import kit.Language.ENGLISH
import kit.Language.ITALIAN
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class LanguageChoiceTest {
    @Test
    fun androidDecidesWhenItKnows() {
        assertEquals(LanguageChoice(ITALIAN, 5), LanguageChoice.now(android = ITALIAN, kept = null, boot = 5))
        assertEquals(LanguageChoice(ENGLISH, 5), LanguageChoice.now(android = ENGLISH, kept = LanguageChoice(ITALIAN, 5), boot = 5))
        assertEquals(LanguageChoice(ENGLISH, 6), LanguageChoice.now(android = ENGLISH, kept = LanguageChoice(ITALIAN, 5), boot = 6))
    }

    /** Android forgets it when the app has chosen an appearance too. */
    @Test
    fun aRestartDoesNotLoseIt() {
        val choice = LanguageChoice.now(android = null, kept = LanguageChoice(ITALIAN, 5), boot = 6)
        assertEquals(LanguageChoice(ITALIAN, 6), choice)
        assertTrue(choice.isLostBy(null))
        assertFalse(choice.isLostBy(ITALIAN))
    }

    /** Without a restart nothing is lost: it was removed in the settings of the phone. */
    @Test
    fun removedInTheSettingsOfThePhone() {
        val choice = LanguageChoice.now(android = null, kept = LanguageChoice(ITALIAN, 5), boot = 5)
        assertEquals(LanguageChoice(null, 5), choice)
        assertFalse(choice.isLostBy(null))
        assertEquals(LanguageChoice(null, 6), LanguageChoice.now(android = null, kept = choice, boot = 6))
    }

    @Test
    fun neverChosen() = assertEquals(LanguageChoice(null, 5), LanguageChoice.now(android = null, kept = null, boot = 5))
}
