namespace MusicBeePlugin
{
    /// <summary>Which Windows power request the karaoke window holds. Kept free of WPF and Win32 so
    /// the rule can be tested: the window passes the result to SetThreadExecutionState.
    ///
    /// The request is only held while a song is playing and the window is drawing (visible, not
    /// minimised, not fully covered); every other state returns <see cref="None"/>, which hands
    /// power management back to Windows. Party mode keeps the system awake as well as the display,
    /// as it always has; "Prevent display sleep" asks only for the display (ES_DISPLAY_REQUIRED).
    /// MusicBee's own playback is not affected either way.</summary>
    internal static class DisplaySleepPolicy
    {
        public const uint None = 0;
        public const uint SystemRequired = 0x1;
        public const uint DisplayRequired = 0x2;
        public const uint Continuous = 0x80000000;

        /// <summary>The ES_* flags to request (without ES_CONTINUOUS), or None.</summary>
        public static uint Flags(bool partyMode, bool preventDisplaySleep, bool playing, bool windowDrawing)
        {
            if (!playing || !windowDrawing) return None;
            if (partyMode) return SystemRequired | DisplayRequired;
            if (preventDisplaySleep) return DisplayRequired;
            return None;
        }

        /// <summary>The argument for SetThreadExecutionState: ES_CONTINUOUS with the flags, so the
        /// request lasts until it is replaced; ES_CONTINUOUS alone clears it.</summary>
        public static uint ExecutionState(uint flags) => Continuous | flags;
    }
}
