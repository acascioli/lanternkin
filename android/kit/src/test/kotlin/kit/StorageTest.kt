package kit

import message.Identity
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AccountStoreTest {
    private val phone = Phone()

    @AfterTest
    fun clean() = phone.close()

    private fun assertNew(startsOver: Boolean, store: AccountStore = phone.launch()) =
        assertEquals(AccountState.New(startsOver), store.load())

    @Test
    fun newPhoneHasNoAccount() = assertNew(startsOver = false)

    @Test
    fun accountOutlivesTheProcess() {
        val created = phone.launch().create(testServer, "Anna")
        val found = ready(phone.launch())
        assertEquals(created.identity.id, found.identity.id)
        assertContentEquals(created.identity.secretKey, found.identity.secretKey)
        assertEquals(created.token, found.token)
        assertEquals(testServer, found.server)
        assertEquals("Anna", found.name)
        assertFalse(found.isRegistered)
    }

    @Test
    fun changesAreRemembered() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        store.change { it.copy(isRegistered = true, figure = Figure.MECH) }
        val found = ready(phone.launch())
        assertTrue(found.isRegistered)
        assertEquals(Figure.MECH, found.figure)
    }

    @Test
    fun lockedVaultNeverCreatesAnIdentity() {
        val id = phone.launch().create(testServer, "Anna").identity.id
        phone.vault.isLocked = true
        val store = phone.launch()
        assertEquals(AccountState.Locked, store.load())
        assertFailsWith<VaultException> { store.create(testServer, "Anna") }
        assertFailsWith<VaultException> { store.nextOrder() }
        phone.vault.isLocked = false
        assertEquals(id, ready(store).identity.id)
    }

    @Test
    fun vaultWithoutPeopleFileStartsAgain() {
        val store = phone.launch()
        val old = store.create(testServer, "Anna")
        store.change { it.copy(isRegistered = true) }
        phone.peopleFile.delete()
        assertNew(startsOver = true)
        assertNew(startsOver = false)
        // The server still has to hear that the old phone is gone.
        assertEquals(listOf(old.token), phone.launch().previous.map { it.token })
        phone.launch().forgetPrevious(old.identity.id)
        assertTrue(phone.launch().previous.isEmpty())
    }

    @Test
    fun phoneThatWasNeverRegisteredLeavesNothingBehind() {
        phone.launch().create(testServer, "Anna")
        phone.peopleFile.delete()
        assertNew(startsOver = true)
        assertTrue(phone.launch().previous.isEmpty())
    }

    /** The file can come back from a copy; the key never does. */
    @Test
    fun peopleWithoutVaultAreDiscarded() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        store.people.put(Person(somebody(), someTime))
        phone.vault.delete()
        val again = phone.launch()
        assertNew(startsOver = true, again)
        assertTrue(again.people.all.isEmpty())
        assertFalse(phone.peopleFile.exists())
    }

    @Test
    fun peopleOfAnotherIdentityAreDiscarded() {
        phone.launch().create(testServer, "Anna")
        PeopleStore(phone.folder).start(Identity.create().id)
        assertNew(startsOver = true)
    }

    @Test
    fun damagedFilesStartAgain() {
        phone.launch().create(testServer, "Anna")
        phone.peopleFile.writeText("{")
        assertNew(startsOver = true)
        phone.vault.write("{".toByteArray())
        assertNew(startsOver = true)
    }

    /** Not the same as damaged: it may only be out of reach, and what it holds cannot be made again. */
    @Test
    fun peopleFileThatCannotBeOpenedIsKept() {
        phone.launch().create(testServer, "Anna")
        phone.peopleFile.setReadable(false)
        assertEquals(AccountState.Locked, phone.launch().load())
        phone.peopleFile.setReadable(true)
        ready(phone.launch())
    }

    @Test
    fun emptyVaultWithALockedFileIsLocked() {
        phone.launch().create(testServer, "Anna")
        val secret = phone.vault.data
        phone.vault.delete()
        phone.peopleFile.setReadable(false)
        assertEquals(AccountState.Locked, phone.launch().load())
        phone.peopleFile.setReadable(true)
        phone.vault.data = secret
        ready(phone.launch())
    }

    @Test
    fun anExistingAccountIsNotReplaced() {
        val store = phone.launch()
        val first = store.create(testServer, "Anna")
        assertFailsWith<IllegalStateException> { store.create(testServer, "Anna") }
        assertEquals(first.identity.id, ready(store).identity.id)
    }

    @Test
    fun eraseLeavesNothing() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        store.erase()
        assertNull(phone.vault.data)
        assertFalse(phone.peopleFile.exists())
        assertNew(startsOver = false, store)
    }

    @Test
    fun aRetiredPhoneIsStillToBeDeletedOnTheServer() {
        val store = phone.launch()
        val old = store.create(testServer, "Anna")
        store.change { it.copy(isRegistered = true) }
        store.retire()
        assertNew(startsOver = false)
        assertEquals(listOf(old.identity.id), phone.launch().previous.map { it.identity.id })
    }

    @Test
    fun theAccountIsNeverPrinted() {
        val account = phone.launch().create(testServer, "Anna")
        assertFalse(account.identity.secretKey.toHexString() in "$account")
        assertFalse(account.token.hex in "$account")
    }
}

class OrderTest {
    private val phone = Phone()

    @AfterTest
    fun clean() = phone.close()

    @Test
    fun orderFollowsTheClock() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        assertEquals(1_000_000, store.nextOrder())
        assertEquals(1_000_001, store.nextOrder())
        phone.now = 2_000_000
        assertEquals(2_000_000, store.nextOrder())
    }

    @Test
    fun orderGrowsWhenTheClockGoesBack() {
        phone.launch().create(testServer, "Anna")
        assertEquals(1_000_000, phone.launch().nextOrder())
        phone.now = 5
        assertEquals(1_000_001, phone.launch().nextOrder())
    }

    @Test
    fun orderJumpsToTheServersLast() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        assertEquals(9_000_001, store.nextOrder(after = 9_000_000))
        assertEquals(9_000_002, store.nextOrder())
        assertEquals(9_000_003, store.nextOrder(after = 3))
    }

    /** Given out and not stored, a number could be used twice after a crash. */
    @Test
    fun orderIsStoredBeforeItIsReturned() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        phone.vault.refusesWrites = true
        assertFailsWith<VaultException> { store.nextOrder() }
        phone.vault.refusesWrites = false
        assertEquals(1_000_000, store.nextOrder())
        assertEquals(1_000_000, ready(phone.launch()).counter)
    }

    @Test
    fun ordersAreNeverRepeatedAcrossThreads() {
        val store = phone.launch()
        store.create(testServer, "Anna")
        val orders = ConcurrentHashMap.newKeySet<Long>()
        (0..<8).map { thread { repeat(25) { orders += store.nextOrder() } } }.forEach { it.join() }
        assertEquals(200, orders.size)
    }
}

class PeopleStoreTest {
    private val phone = Phone()

    @AfterTest
    fun clean() = phone.close()

    private fun store(): PeopleStore {
        val store = phone.launch()
        if (store.load() is AccountState.New) store.create(testServer, "Anna")
        return store.people
    }

    @Test
    fun peopleOutliveTheProcess() {
        val person = Person(
            somebody("Zoë", Platform.ANDROID), someTime, lastCounter = 7,
            last = Received(position(counter = 7), receivedAt = 120), figureNumber = 200,
            status = PeerStatus(SharingState.PAUSED, since = 3, until = 9), hasAgreed = true,
        )
        store().put(person)
        assertEquals(listOf(person), store().all)
        assertNull(person.figure)
    }

    @Test
    fun peopleAreSortedByName() {
        val people = store()
        for (name in listOf("marco", "Zoë", "Anna", "Élodie")) people.put(Person(somebody(name), someTime))
        assertEquals(listOf("Anna", "Élodie", "marco", "Zoë"), people.all.map { it.card.name })
    }

    @Test
    fun puttingTheSamePersonReplacesThem() {
        val people = store()
        val card = somebody("Marco")
        people.put(Person(card, someTime))
        people.put(Person(PersonCard.of(card.contact, "Papà", Platform.IOS)!!, someTime))
        assertEquals(listOf("Papà"), people.all.map { it.card.name })
    }

    @Test
    fun changesToSomebodyRemovedAreIgnored() {
        val people = store()
        val person = Person(somebody(), someTime)
        people.put(person)
        people.revoke(person.id)
        people.change(person.id) { it.copy(lastCounter = 5) }
        assertTrue(people.all.isEmpty())
        val again = store()
        assertTrue(again.all.isEmpty())
        assertEquals(listOf(person.id), again.revoked)
        again.forget(person.id)
        assertTrue(store().revoked.isEmpty())
    }

    @Test
    fun failedWriteChangesNothing() {
        val people = store()
        people.put(Person(somebody("Marco"), someTime))
        phone.folder.setWritable(false)
        assertFailsWith<java.io.IOException> { people.put(Person(somebody("Zoë"), someTime)) }
        assertEquals(listOf("Marco"), people.all.map { it.card.name })
    }
}

class FileVaultTest {
    private val phone = Phone()

    @AfterTest
    fun clean() = phone.close()

    /** Stands for the key in the chip of the phone. */
    private class Key(private val mask: Byte = 0x5A, var isBusy: Boolean = false) : FileVault.Key {
        override fun seal(plain: ByteArray): ByteArray = flip(plain)
        override fun open(sealed: ByteArray): ByteArray? {
            if (isBusy) throw VaultException("busy")
            return flip(sealed).takeIf { mask == 0x5A.toByte() }
        }

        private fun flip(bytes: ByteArray) = ByteArray(bytes.size) { (bytes[it].toInt() xor mask.toInt()).toByte() }
    }

    private val file = File(phone.folder, "account")
    private val secret = "the secret".toByteArray()

    @Test
    fun theSecretIsNeverWrittenAsItIs() {
        FileVault(file, Key()).write(secret)
        assertFalse("secret" in file.readText(Charsets.ISO_8859_1))
        assertContentEquals(secret, FileVault(file, Key()).read())
    }

    @Test
    fun nothingWrittenIsNothing() = assertNull(FileVault(file, Key()).read())

    @Test
    fun deletedIsNothing() {
        val vault = FileVault(file, Key())
        vault.write(secret)
        vault.delete()
        assertNull(vault.read())
        assertFalse(file.exists())
    }

    /** The key does not answer now, but may later: the account must not be thrown away. */
    @Test
    fun aKeyThatDoesNotAnswerIsAnError() {
        FileVault(file, Key()).write(secret)
        assertFailsWith<VaultException> { FileVault(file, Key(isBusy = true)).read() }
    }

    /** A copy of the file on another phone, where the key is not. */
    @Test
    fun aFileWithoutItsKeyIsDamaged() {
        FileVault(file, Key()).write(secret)
        assertContentEquals(ByteArray(0), FileVault(file, Key(mask = 1)).read())
    }
}
