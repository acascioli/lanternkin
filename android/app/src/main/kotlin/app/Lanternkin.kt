package app

import android.app.Application
import android.content.Context
import app.porchlightmap.mobile.BuildConfig
import kit.ServerAddress

/**
 * Everything starts here and not from a screen: Android also starts the app in the background, where
 * no screen ever appears. The screens and the service find the same model.
 */
class Lanternkin : Application() {
    lateinit var model: AppModel
        private set

    override fun onCreate() {
        super.onCreate()
        // A server on the same machine, without encryption: only for tests.
        ServerAddress.acceptsThisMachine = BuildConfig.DEBUG
        Words.start(this)
        model = AppModel(this)
        model.start()
    }
}

val Context.model get() = (applicationContext as Lanternkin).model
