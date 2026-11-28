public let stableAeroSpaceAppId: String = "com.bartoszmagier.kafel"
public let cliName: String = "kafel"
#if DEBUG
    public let aeroSpaceAppId: String = "com.bartoszmagier.kafel.debug"
    public let aeroSpaceAppName: String = "Kafel-Debug"
#else
    public let aeroSpaceAppId: String = stableAeroSpaceAppId
    public let aeroSpaceAppName: String = "Kafel"
#endif
