package dev.abraham.libroam

import android.app.Application
import androidx.work.Configuration

class LibroamApplication :
    Application(),
    Configuration.Provider {
    /** Starts WorkManager when it is needed, instead of whenever the app starts. */
    override val workManagerConfiguration: Configuration
        get() = Configuration.Builder().build()
}
