/// An SMB2/NTSTATUS status code reported by an SMB server.
///
/// Known status codes are provided as static constants such as ``accessDenied`` and ``objectNameNotFound``.
/// Unknown status codes preserve their raw value in ``rawValue``.
public struct SMBStatus: RawRepresentable, Equatable, Hashable, CustomStringConvertible, Sendable {
    /// The severity bits of an ``SMBStatus``.
    public enum Severity: UInt32, Equatable, Hashable, CaseIterable, Sendable {
        case success = 0x0000_0000
        case info = 0x4000_0000
        case warning = 0x8000_0000
        case error = 0xC000_0000

        static let mask: UInt32 = 0xC000_0000
    }

    /// The raw 32-bit NTSTATUS value.
    public let rawValue: UInt32

    /// Creates a status from its raw 32-bit NTSTATUS value.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let success = SMBStatus(rawValue: 0x0000_0000)
    public static let shutdown = SMBStatus(rawValue: 0xFFFF_FFFF)
    public static let pending = SMBStatus(rawValue: 0x0000_0103)
    public static let smbBadFid = SMBStatus(rawValue: 0x0006_0001)
    public static let noMoreFiles = SMBStatus(rawValue: 0x8000_0006)
    public static let unsuccessful = SMBStatus(rawValue: 0xC000_0001)
    public static let notImplemented = SMBStatus(rawValue: 0xC000_0002)
    public static let invalidInfoClass = SMBStatus(rawValue: 0xC000_0003)
    public static let infoLengthMismatch = SMBStatus(rawValue: 0xC000_0004)
    public static let accessViolation = SMBStatus(rawValue: 0xC000_0005)
    public static let inPageError = SMBStatus(rawValue: 0xC000_0006)
    public static let pagefileQuota = SMBStatus(rawValue: 0xC000_0007)
    public static let invalidHandle = SMBStatus(rawValue: 0xC000_0008)
    public static let badInitialStack = SMBStatus(rawValue: 0xC000_0009)
    public static let badInitialPc = SMBStatus(rawValue: 0xC000_000A)
    public static let invalidCid = SMBStatus(rawValue: 0xC000_000B)
    public static let timerNotCanceled = SMBStatus(rawValue: 0xC000_000C)
    public static let invalidParameter = SMBStatus(rawValue: 0xC000_000D)
    public static let noSuchDevice = SMBStatus(rawValue: 0xC000_000E)
    public static let noSuchFile = SMBStatus(rawValue: 0xC000_000F)
    public static let invalidDeviceRequest = SMBStatus(rawValue: 0xC000_0010)
    public static let endOfFile = SMBStatus(rawValue: 0xC000_0011)
    public static let wrongVolume = SMBStatus(rawValue: 0xC000_0012)
    public static let noMediaInDevice = SMBStatus(rawValue: 0xC000_0013)
    public static let unrecognizedMedia = SMBStatus(rawValue: 0xC000_0014)
    public static let nonexistentSector = SMBStatus(rawValue: 0xC000_0015)
    public static let moreProcessingRequired = SMBStatus(rawValue: 0xC000_0016)
    public static let noMemory = SMBStatus(rawValue: 0xC000_0017)
    public static let conflictingAddresses = SMBStatus(rawValue: 0xC000_0018)
    public static let notMappedView = SMBStatus(rawValue: 0xC000_0019)
    public static let unableToFreeVm = SMBStatus(rawValue: 0xC000_001A)
    public static let unableToDeleteSection = SMBStatus(rawValue: 0xC000_001B)
    public static let invalidSystemService = SMBStatus(rawValue: 0xC000_001C)
    public static let illegalInstruction = SMBStatus(rawValue: 0xC000_001D)
    public static let invalidLockSequence = SMBStatus(rawValue: 0xC000_001E)
    public static let invalidViewSize = SMBStatus(rawValue: 0xC000_001F)
    public static let invalidFileForSection = SMBStatus(rawValue: 0xC000_0020)
    public static let alreadyCommitted = SMBStatus(rawValue: 0xC000_0021)
    public static let accessDenied = SMBStatus(rawValue: 0xC000_0022)
    public static let bufferTooSmall = SMBStatus(rawValue: 0xC000_0023)
    public static let objectTypeMismatch = SMBStatus(rawValue: 0xC000_0024)
    public static let noncontinuableException = SMBStatus(rawValue: 0xC000_0025)
    public static let invalidDisposition = SMBStatus(rawValue: 0xC000_0026)
    public static let unwind = SMBStatus(rawValue: 0xC000_0027)
    public static let badStack = SMBStatus(rawValue: 0xC000_0028)
    public static let invalidUnwindTarget = SMBStatus(rawValue: 0xC000_0029)
    public static let notLocked = SMBStatus(rawValue: 0xC000_002A)
    public static let parityError = SMBStatus(rawValue: 0xC000_002B)
    public static let unableToDecommitVm = SMBStatus(rawValue: 0xC000_002C)
    public static let notCommitted = SMBStatus(rawValue: 0xC000_002D)
    public static let invalidPortAttributes = SMBStatus(rawValue: 0xC000_002E)
    public static let portMessageTooLong = SMBStatus(rawValue: 0xC000_002F)
    public static let invalidParameterMix = SMBStatus(rawValue: 0xC000_0030)
    public static let invalidQuotaLower = SMBStatus(rawValue: 0xC000_0031)
    public static let diskCorruptError = SMBStatus(rawValue: 0xC000_0032)
    public static let objectNameInvalid = SMBStatus(rawValue: 0xC000_0033)
    public static let objectNameNotFound = SMBStatus(rawValue: 0xC000_0034)
    public static let objectNameCollision = SMBStatus(rawValue: 0xC000_0035)
    public static let handleNotWaitable = SMBStatus(rawValue: 0xC000_0036)
    public static let portDisconnected = SMBStatus(rawValue: 0xC000_0037)
    public static let deviceAlreadyAttached = SMBStatus(rawValue: 0xC000_0038)
    public static let objectPathInvalid = SMBStatus(rawValue: 0xC000_0039)
    public static let objectPathNotFound = SMBStatus(rawValue: 0xC000_003A)
    public static let objectPathSyntaxBad = SMBStatus(rawValue: 0xC000_003B)
    public static let dataOverrun = SMBStatus(rawValue: 0xC000_003C)
    public static let dataLateError = SMBStatus(rawValue: 0xC000_003D)
    public static let dataError = SMBStatus(rawValue: 0xC000_003E)
    public static let crcError = SMBStatus(rawValue: 0xC000_003F)
    public static let sectionTooBig = SMBStatus(rawValue: 0xC000_0040)
    public static let portConnectionRefused = SMBStatus(rawValue: 0xC000_0041)
    public static let invalidPortHandle = SMBStatus(rawValue: 0xC000_0042)
    public static let sharingViolation = SMBStatus(rawValue: 0xC000_0043)
    public static let quotaExceeded = SMBStatus(rawValue: 0xC000_0044)
    public static let invalidPageProtection = SMBStatus(rawValue: 0xC000_0045)
    public static let mutantNotOwned = SMBStatus(rawValue: 0xC000_0046)
    public static let semaphoreLimitExceeded = SMBStatus(rawValue: 0xC000_0047)
    public static let portAlreadySet = SMBStatus(rawValue: 0xC000_0048)
    public static let sectionNotImage = SMBStatus(rawValue: 0xC000_0049)
    public static let suspendCountExceeded = SMBStatus(rawValue: 0xC000_004A)
    public static let threadIsTerminating = SMBStatus(rawValue: 0xC000_004B)
    public static let badWorkingSetLimit = SMBStatus(rawValue: 0xC000_004C)
    public static let incompatibleFileMap = SMBStatus(rawValue: 0xC000_004D)
    public static let sectionProtection = SMBStatus(rawValue: 0xC000_004E)
    public static let easNotSupported = SMBStatus(rawValue: 0xC000_004F)
    public static let eaTooLarge = SMBStatus(rawValue: 0xC000_0050)
    public static let nonexistentEaEntry = SMBStatus(rawValue: 0xC000_0051)
    public static let noEasOnFile = SMBStatus(rawValue: 0xC000_0052)
    public static let eaCorruptError = SMBStatus(rawValue: 0xC000_0053)
    public static let fileLockConflict = SMBStatus(rawValue: 0xC000_0054)
    public static let lockNotGranted = SMBStatus(rawValue: 0xC000_0055)
    public static let deletePending = SMBStatus(rawValue: 0xC000_0056)
    public static let ctlFileNotSupported = SMBStatus(rawValue: 0xC000_0057)
    public static let unknownRevision = SMBStatus(rawValue: 0xC000_0058)
    public static let revisionMismatch = SMBStatus(rawValue: 0xC000_0059)
    public static let invalidOwner = SMBStatus(rawValue: 0xC000_005A)
    public static let invalidPrimaryGroup = SMBStatus(rawValue: 0xC000_005B)
    public static let noImpersonationToken = SMBStatus(rawValue: 0xC000_005C)
    public static let cantDisableMandatory = SMBStatus(rawValue: 0xC000_005D)
    public static let noLogonServers = SMBStatus(rawValue: 0xC000_005E)
    public static let noSuchLogonSession = SMBStatus(rawValue: 0xC000_005F)
    public static let noSuchPrivilege = SMBStatus(rawValue: 0xC000_0060)
    public static let privilegeNotHeld = SMBStatus(rawValue: 0xC000_0061)
    public static let invalidAccountName = SMBStatus(rawValue: 0xC000_0062)
    public static let userExists = SMBStatus(rawValue: 0xC000_0063)
    public static let noSuchUser = SMBStatus(rawValue: 0xC000_0064)
    public static let groupExists = SMBStatus(rawValue: 0xC000_0065)
    public static let noSuchGroup = SMBStatus(rawValue: 0xC000_0066)
    public static let memberInGroup = SMBStatus(rawValue: 0xC000_0067)
    public static let memberNotInGroup = SMBStatus(rawValue: 0xC000_0068)
    public static let lastAdmin = SMBStatus(rawValue: 0xC000_0069)
    public static let wrongPassword = SMBStatus(rawValue: 0xC000_006A)
    public static let illFormedPassword = SMBStatus(rawValue: 0xC000_006B)
    public static let passwordRestriction = SMBStatus(rawValue: 0xC000_006C)
    public static let logonFailure = SMBStatus(rawValue: 0xC000_006D)
    public static let accountRestriction = SMBStatus(rawValue: 0xC000_006E)
    public static let invalidLogonHours = SMBStatus(rawValue: 0xC000_006F)
    public static let invalidWorkstation = SMBStatus(rawValue: 0xC000_0070)
    public static let passwordExpired = SMBStatus(rawValue: 0xC000_0071)
    public static let accountDisabled = SMBStatus(rawValue: 0xC000_0072)
    public static let noneMapped = SMBStatus(rawValue: 0xC000_0073)
    public static let tooManyLuidsRequested = SMBStatus(rawValue: 0xC000_0074)
    public static let luidsExhausted = SMBStatus(rawValue: 0xC000_0075)
    public static let invalidSubAuthority = SMBStatus(rawValue: 0xC000_0076)
    public static let invalidAcl = SMBStatus(rawValue: 0xC000_0077)
    public static let invalidSid = SMBStatus(rawValue: 0xC000_0078)
    public static let invalidSecurityDescr = SMBStatus(rawValue: 0xC000_0079)
    public static let procedureNotFound = SMBStatus(rawValue: 0xC000_007A)
    public static let invalidImageFormat = SMBStatus(rawValue: 0xC000_007B)
    public static let noToken = SMBStatus(rawValue: 0xC000_007C)
    public static let badInheritanceAcl = SMBStatus(rawValue: 0xC000_007D)
    public static let rangeNotLocked = SMBStatus(rawValue: 0xC000_007E)
    public static let diskFull = SMBStatus(rawValue: 0xC000_007F)
    public static let serverDisabled = SMBStatus(rawValue: 0xC000_0080)
    public static let serverNotDisabled = SMBStatus(rawValue: 0xC000_0081)
    public static let tooManyGuidsRequested = SMBStatus(rawValue: 0xC000_0082)
    public static let guidsExhausted = SMBStatus(rawValue: 0xC000_0083)
    public static let invalidIDAuthority = SMBStatus(rawValue: 0xC000_0084)
    public static let agentsExhausted = SMBStatus(rawValue: 0xC000_0085)
    public static let invalidVolumeLabel = SMBStatus(rawValue: 0xC000_0086)
    public static let sectionNotExtended = SMBStatus(rawValue: 0xC000_0087)
    public static let notMappedData = SMBStatus(rawValue: 0xC000_0088)
    public static let resourceDataNotFound = SMBStatus(rawValue: 0xC000_0089)
    public static let resourceTypeNotFound = SMBStatus(rawValue: 0xC000_008A)
    public static let resourceNameNotFound = SMBStatus(rawValue: 0xC000_008B)
    public static let arrayBoundsExceeded = SMBStatus(rawValue: 0xC000_008C)
    public static let floatDenormalOperand = SMBStatus(rawValue: 0xC000_008D)
    public static let floatDivideByZero = SMBStatus(rawValue: 0xC000_008E)
    public static let floatInexactResult = SMBStatus(rawValue: 0xC000_008F)
    public static let floatInvalidOperation = SMBStatus(rawValue: 0xC000_0090)
    public static let floatOverflow = SMBStatus(rawValue: 0xC000_0091)
    public static let floatStackCheck = SMBStatus(rawValue: 0xC000_0092)
    public static let floatUnderflow = SMBStatus(rawValue: 0xC000_0093)
    public static let integerDivideByZero = SMBStatus(rawValue: 0xC000_0094)
    public static let integerOverflow = SMBStatus(rawValue: 0xC000_0095)
    public static let privilegedInstruction = SMBStatus(rawValue: 0xC000_0096)
    public static let tooManyPagingFiles = SMBStatus(rawValue: 0xC000_0097)
    public static let fileInvalid = SMBStatus(rawValue: 0xC000_0098)
    public static let allottedSpaceExceeded = SMBStatus(rawValue: 0xC000_0099)
    public static let insufficientResources = SMBStatus(rawValue: 0xC000_009A)
    public static let dfsExitPathFound = SMBStatus(rawValue: 0xC000_009B)
    public static let deviceDataError = SMBStatus(rawValue: 0xC000_009C)
    public static let deviceNotConnected = SMBStatus(rawValue: 0xC000_009D)
    public static let devicePowerFailure = SMBStatus(rawValue: 0xC000_009E)
    public static let freeVmNotAtBase = SMBStatus(rawValue: 0xC000_009F)
    public static let memoryNotAllocated = SMBStatus(rawValue: 0xC000_00A0)
    public static let workingSetQuota = SMBStatus(rawValue: 0xC000_00A1)
    public static let mediaWriteProtected = SMBStatus(rawValue: 0xC000_00A2)
    public static let deviceNotReady = SMBStatus(rawValue: 0xC000_00A3)
    public static let invalidGroupAttributes = SMBStatus(rawValue: 0xC000_00A4)
    public static let badImpersonationLevel = SMBStatus(rawValue: 0xC000_00A5)
    public static let cantOpenAnonymous = SMBStatus(rawValue: 0xC000_00A6)
    public static let badValidationClass = SMBStatus(rawValue: 0xC000_00A7)
    public static let badTokenType = SMBStatus(rawValue: 0xC000_00A8)
    public static let badMasterBootRecord = SMBStatus(rawValue: 0xC000_00A9)
    public static let instructionMisalignment = SMBStatus(rawValue: 0xC000_00AA)
    public static let instanceNotAvailable = SMBStatus(rawValue: 0xC000_00AB)
    public static let pipeNotAvailable = SMBStatus(rawValue: 0xC000_00AC)
    public static let invalidPipeState = SMBStatus(rawValue: 0xC000_00AD)
    public static let pipeBusy = SMBStatus(rawValue: 0xC000_00AE)
    public static let illegalFunction = SMBStatus(rawValue: 0xC000_00AF)
    public static let pipeDisconnected = SMBStatus(rawValue: 0xC000_00B0)
    public static let pipeClosing = SMBStatus(rawValue: 0xC000_00B1)
    public static let pipeConnected = SMBStatus(rawValue: 0xC000_00B2)
    public static let pipeListening = SMBStatus(rawValue: 0xC000_00B3)
    public static let invalidReadMode = SMBStatus(rawValue: 0xC000_00B4)
    public static let ioTimeout = SMBStatus(rawValue: 0xC000_00B5)
    public static let fileForcedClosed = SMBStatus(rawValue: 0xC000_00B6)
    public static let profilingNotStarted = SMBStatus(rawValue: 0xC000_00B7)
    public static let profilingNotStopped = SMBStatus(rawValue: 0xC000_00B8)
    public static let couldNotInterpret = SMBStatus(rawValue: 0xC000_00B9)
    public static let fileIsADirectory = SMBStatus(rawValue: 0xC000_00BA)
    public static let notSupported = SMBStatus(rawValue: 0xC000_00BB)
    public static let remoteNotListening = SMBStatus(rawValue: 0xC000_00BC)
    public static let duplicateName = SMBStatus(rawValue: 0xC000_00BD)
    public static let badNetworkPath = SMBStatus(rawValue: 0xC000_00BE)
    public static let networkBusy = SMBStatus(rawValue: 0xC000_00BF)
    public static let deviceDoesNotExist = SMBStatus(rawValue: 0xC000_00C0)
    public static let tooManyCommands = SMBStatus(rawValue: 0xC000_00C1)
    public static let adapterHardwareError = SMBStatus(rawValue: 0xC000_00C2)
    public static let invalidNetworkResponse = SMBStatus(rawValue: 0xC000_00C3)
    public static let unexpectedNetworkError = SMBStatus(rawValue: 0xC000_00C4)
    public static let badRemoteAdapter = SMBStatus(rawValue: 0xC000_00C5)
    public static let printQueueFull = SMBStatus(rawValue: 0xC000_00C6)
    public static let noSpoolSpace = SMBStatus(rawValue: 0xC000_00C7)
    public static let printCancelled = SMBStatus(rawValue: 0xC000_00C8)
    public static let networkNameDeleted = SMBStatus(rawValue: 0xC000_00C9)
    public static let networkAccessDenied = SMBStatus(rawValue: 0xC000_00CA)
    public static let badDeviceType = SMBStatus(rawValue: 0xC000_00CB)
    public static let badNetworkName = SMBStatus(rawValue: 0xC000_00CC)
    public static let tooManyNames = SMBStatus(rawValue: 0xC000_00CD)
    public static let tooManySessions = SMBStatus(rawValue: 0xC000_00CE)
    public static let sharingPaused = SMBStatus(rawValue: 0xC000_00CF)
    public static let requestNotAccepted = SMBStatus(rawValue: 0xC000_00D0)
    public static let redirectorPaused = SMBStatus(rawValue: 0xC000_00D1)
    public static let netWriteFault = SMBStatus(rawValue: 0xC000_00D2)
    public static let profilingAtLimit = SMBStatus(rawValue: 0xC000_00D3)
    public static let notSameDevice = SMBStatus(rawValue: 0xC000_00D4)
    public static let fileRenamed = SMBStatus(rawValue: 0xC000_00D5)
    public static let virtualCircuitClosed = SMBStatus(rawValue: 0xC000_00D6)
    public static let noSecurityOnObject = SMBStatus(rawValue: 0xC000_00D7)
    public static let cantWait = SMBStatus(rawValue: 0xC000_00D8)
    public static let pipeEmpty = SMBStatus(rawValue: 0xC000_00D9)
    public static let cantAccessDomainInfo = SMBStatus(rawValue: 0xC000_00DA)
    public static let cantTerminateSelf = SMBStatus(rawValue: 0xC000_00DB)
    public static let invalidServerState = SMBStatus(rawValue: 0xC000_00DC)
    public static let invalidDomainState = SMBStatus(rawValue: 0xC000_00DD)
    public static let invalidDomainRole = SMBStatus(rawValue: 0xC000_00DE)
    public static let noSuchDomain = SMBStatus(rawValue: 0xC000_00DF)
    public static let domainExists = SMBStatus(rawValue: 0xC000_00E0)
    public static let domainLimitExceeded = SMBStatus(rawValue: 0xC000_00E1)
    public static let oplockNotGranted = SMBStatus(rawValue: 0xC000_00E2)
    public static let invalidOplockProtocol = SMBStatus(rawValue: 0xC000_00E3)
    public static let internalDbCorruption = SMBStatus(rawValue: 0xC000_00E4)
    public static let internalError = SMBStatus(rawValue: 0xC000_00E5)
    public static let genericNotMapped = SMBStatus(rawValue: 0xC000_00E6)
    public static let badDescriptorFormat = SMBStatus(rawValue: 0xC000_00E7)
    public static let invalidUserBuffer = SMBStatus(rawValue: 0xC000_00E8)
    public static let unexpectedIoError = SMBStatus(rawValue: 0xC000_00E9)
    public static let unexpectedMmCreateErr = SMBStatus(rawValue: 0xC000_00EA)
    public static let unexpectedMmMapError = SMBStatus(rawValue: 0xC000_00EB)
    public static let unexpectedMmExtendErr = SMBStatus(rawValue: 0xC000_00EC)
    public static let notLogonProcess = SMBStatus(rawValue: 0xC000_00ED)
    public static let logonSessionExists = SMBStatus(rawValue: 0xC000_00EE)
    public static let invalidParameter1 = SMBStatus(rawValue: 0xC000_00EF)
    public static let invalidParameter2 = SMBStatus(rawValue: 0xC000_00F0)
    public static let invalidParameter3 = SMBStatus(rawValue: 0xC000_00F1)
    public static let invalidParameter4 = SMBStatus(rawValue: 0xC000_00F2)
    public static let invalidParameter5 = SMBStatus(rawValue: 0xC000_00F3)
    public static let invalidParameter6 = SMBStatus(rawValue: 0xC000_00F4)
    public static let invalidParameter7 = SMBStatus(rawValue: 0xC000_00F5)
    public static let invalidParameter8 = SMBStatus(rawValue: 0xC000_00F6)
    public static let invalidParameter9 = SMBStatus(rawValue: 0xC000_00F7)
    public static let invalidParameter10 = SMBStatus(rawValue: 0xC000_00F8)
    public static let invalidParameter11 = SMBStatus(rawValue: 0xC000_00F9)
    public static let invalidParameter12 = SMBStatus(rawValue: 0xC000_00FA)
    public static let redirectorNotStarted = SMBStatus(rawValue: 0xC000_00FB)
    public static let redirectorStarted = SMBStatus(rawValue: 0xC000_00FC)
    public static let stackOverflow = SMBStatus(rawValue: 0xC000_00FD)
    public static let noSuchPackage = SMBStatus(rawValue: 0xC000_00FE)
    public static let badFunctionTable = SMBStatus(rawValue: 0xC000_00FF)
    public static let directoryNotEmpty = SMBStatus(rawValue: 0xC000_0101)
    public static let fileCorruptError = SMBStatus(rawValue: 0xC000_0102)
    public static let notADirectory = SMBStatus(rawValue: 0xC000_0103)
    public static let badLogonSessionState = SMBStatus(rawValue: 0xC000_0104)
    public static let logonSessionCollision = SMBStatus(rawValue: 0xC000_0105)
    public static let nameTooLong = SMBStatus(rawValue: 0xC000_0106)
    public static let filesOpen = SMBStatus(rawValue: 0xC000_0107)
    public static let connectionInUse = SMBStatus(rawValue: 0xC000_0108)
    public static let messageNotFound = SMBStatus(rawValue: 0xC000_0109)
    public static let processIsTerminating = SMBStatus(rawValue: 0xC000_010A)
    public static let invalidLogonType = SMBStatus(rawValue: 0xC000_010B)
    public static let noGuidTranslation = SMBStatus(rawValue: 0xC000_010C)
    public static let cannotImpersonate = SMBStatus(rawValue: 0xC000_010D)
    public static let imageAlreadyLoaded = SMBStatus(rawValue: 0xC000_010E)
    public static let abiosNotPresent = SMBStatus(rawValue: 0xC000_010F)
    public static let abiosLidNotExist = SMBStatus(rawValue: 0xC000_0110)
    public static let abiosLidAlreadyOwned = SMBStatus(rawValue: 0xC000_0111)
    public static let abiosNotLidOwner = SMBStatus(rawValue: 0xC000_0112)
    public static let abiosInvalidCommand = SMBStatus(rawValue: 0xC000_0113)
    public static let abiosInvalidLid = SMBStatus(rawValue: 0xC000_0114)
    public static let abiosSelectorNotAvailable = SMBStatus(rawValue: 0xC000_0115)
    public static let abiosInvalidSelector = SMBStatus(rawValue: 0xC000_0116)
    public static let noLdt = SMBStatus(rawValue: 0xC000_0117)
    public static let invalidLdtSize = SMBStatus(rawValue: 0xC000_0118)
    public static let invalidLdtOffset = SMBStatus(rawValue: 0xC000_0119)
    public static let invalidLdtDescriptor = SMBStatus(rawValue: 0xC000_011A)
    public static let invalidImageNeFormat = SMBStatus(rawValue: 0xC000_011B)
    public static let rxactInvalidState = SMBStatus(rawValue: 0xC000_011C)
    public static let rxactCommitFailure = SMBStatus(rawValue: 0xC000_011D)
    public static let mappedFileSizeZero = SMBStatus(rawValue: 0xC000_011E)
    public static let tooManyOpenedFiles = SMBStatus(rawValue: 0xC000_011F)
    public static let cancelled = SMBStatus(rawValue: 0xC000_0120)
    public static let cannotDelete = SMBStatus(rawValue: 0xC000_0121)
    public static let invalidComputerName = SMBStatus(rawValue: 0xC000_0122)
    public static let fileDeleted = SMBStatus(rawValue: 0xC000_0123)
    public static let specialAccount = SMBStatus(rawValue: 0xC000_0124)
    public static let specialGroup = SMBStatus(rawValue: 0xC000_0125)
    public static let specialUser = SMBStatus(rawValue: 0xC000_0126)
    public static let membersPrimaryGroup = SMBStatus(rawValue: 0xC000_0127)
    public static let fileClosed = SMBStatus(rawValue: 0xC000_0128)
    public static let tooManyThreads = SMBStatus(rawValue: 0xC000_0129)
    public static let threadNotInProcess = SMBStatus(rawValue: 0xC000_012A)
    public static let tokenAlreadyInUse = SMBStatus(rawValue: 0xC000_012B)
    public static let pagefileQuotaExceeded = SMBStatus(rawValue: 0xC000_012C)
    public static let commitmentLimit = SMBStatus(rawValue: 0xC000_012D)
    public static let invalidImageLeFormat = SMBStatus(rawValue: 0xC000_012E)
    public static let invalidImageNotMz = SMBStatus(rawValue: 0xC000_012F)
    public static let invalidImageProtect = SMBStatus(rawValue: 0xC000_0130)
    public static let invalidImageWin16 = SMBStatus(rawValue: 0xC000_0131)
    public static let logonServerConflict = SMBStatus(rawValue: 0xC000_0132)
    public static let timeDifferenceAtDc = SMBStatus(rawValue: 0xC000_0133)
    public static let synchronizationRequired = SMBStatus(rawValue: 0xC000_0134)
    public static let dllNotFound = SMBStatus(rawValue: 0xC000_0135)
    public static let openFailed = SMBStatus(rawValue: 0xC000_0136)
    public static let ioPrivilegeFailed = SMBStatus(rawValue: 0xC000_0137)
    public static let ordinalNotFound = SMBStatus(rawValue: 0xC000_0138)
    public static let entrypointNotFound = SMBStatus(rawValue: 0xC000_0139)
    public static let controlCExit = SMBStatus(rawValue: 0xC000_013A)
    public static let localDisconnect = SMBStatus(rawValue: 0xC000_013B)
    public static let remoteDisconnect = SMBStatus(rawValue: 0xC000_013C)
    public static let remoteResources = SMBStatus(rawValue: 0xC000_013D)
    public static let linkFailed = SMBStatus(rawValue: 0xC000_013E)
    public static let linkTimeout = SMBStatus(rawValue: 0xC000_013F)
    public static let invalidConnection = SMBStatus(rawValue: 0xC000_0140)
    public static let invalidAddress = SMBStatus(rawValue: 0xC000_0141)
    public static let dllInitFailed = SMBStatus(rawValue: 0xC000_0142)
    public static let missingSystemfile = SMBStatus(rawValue: 0xC000_0143)
    public static let unhandledException = SMBStatus(rawValue: 0xC000_0144)
    public static let appInitFailure = SMBStatus(rawValue: 0xC000_0145)
    public static let pagefileCreateFailed = SMBStatus(rawValue: 0xC000_0146)
    public static let noPagefile = SMBStatus(rawValue: 0xC000_0147)
    public static let invalidLevel = SMBStatus(rawValue: 0xC000_0148)
    public static let wrongPasswordCore = SMBStatus(rawValue: 0xC000_0149)
    public static let illegalFloatContext = SMBStatus(rawValue: 0xC000_014A)
    public static let pipeBroken = SMBStatus(rawValue: 0xC000_014B)
    public static let registryCorrupt = SMBStatus(rawValue: 0xC000_014C)
    public static let registryIoFailed = SMBStatus(rawValue: 0xC000_014D)
    public static let noEventPair = SMBStatus(rawValue: 0xC000_014E)
    public static let unrecognizedVolume = SMBStatus(rawValue: 0xC000_014F)
    public static let serialNoDeviceInited = SMBStatus(rawValue: 0xC000_0150)
    public static let noSuchAlias = SMBStatus(rawValue: 0xC000_0151)
    public static let memberNotInAlias = SMBStatus(rawValue: 0xC000_0152)
    public static let memberInAlias = SMBStatus(rawValue: 0xC000_0153)
    public static let aliasExists = SMBStatus(rawValue: 0xC000_0154)
    public static let logonNotGranted = SMBStatus(rawValue: 0xC000_0155)
    public static let tooManySecrets = SMBStatus(rawValue: 0xC000_0156)
    public static let secretTooLong = SMBStatus(rawValue: 0xC000_0157)
    public static let internalDbError = SMBStatus(rawValue: 0xC000_0158)
    public static let fullscreenMode = SMBStatus(rawValue: 0xC000_0159)
    public static let tooManyContextIDs = SMBStatus(rawValue: 0xC000_015A)
    public static let logonTypeNotGranted = SMBStatus(rawValue: 0xC000_015B)
    public static let notRegistryFile = SMBStatus(rawValue: 0xC000_015C)
    public static let ntCrossEncryptionRequired = SMBStatus(rawValue: 0xC000_015D)
    public static let domainCtrlrConfigError = SMBStatus(rawValue: 0xC000_015E)
    public static let ftMissingMember = SMBStatus(rawValue: 0xC000_015F)
    public static let illFormedServiceEntry = SMBStatus(rawValue: 0xC000_0160)
    public static let illegalCharacter = SMBStatus(rawValue: 0xC000_0161)
    public static let unmappableCharacter = SMBStatus(rawValue: 0xC000_0162)
    public static let undefinedCharacter = SMBStatus(rawValue: 0xC000_0163)
    public static let floppyVolume = SMBStatus(rawValue: 0xC000_0164)
    public static let floppyIDMarkNotFound = SMBStatus(rawValue: 0xC000_0165)
    public static let floppyWrongCylinder = SMBStatus(rawValue: 0xC000_0166)
    public static let floppyUnknownError = SMBStatus(rawValue: 0xC000_0167)
    public static let floppyBadRegisters = SMBStatus(rawValue: 0xC000_0168)
    public static let diskRecalibrateFailed = SMBStatus(rawValue: 0xC000_0169)
    public static let diskOperationFailed = SMBStatus(rawValue: 0xC000_016A)
    public static let diskResetFailed = SMBStatus(rawValue: 0xC000_016B)
    public static let sharedIrqBusy = SMBStatus(rawValue: 0xC000_016C)
    public static let ftOrphaning = SMBStatus(rawValue: 0xC000_016D)
    public static let partitionFailure = SMBStatus(rawValue: 0xC000_0172)
    public static let invalidBlockLength = SMBStatus(rawValue: 0xC000_0173)
    public static let deviceNotPartitioned = SMBStatus(rawValue: 0xC000_0174)
    public static let unableToLockMedia = SMBStatus(rawValue: 0xC000_0175)
    public static let unableToUnloadMedia = SMBStatus(rawValue: 0xC000_0176)
    public static let eomOverflow = SMBStatus(rawValue: 0xC000_0177)
    public static let noMedia = SMBStatus(rawValue: 0xC000_0178)
    public static let noSuchMember = SMBStatus(rawValue: 0xC000_017A)
    public static let invalidMember = SMBStatus(rawValue: 0xC000_017B)
    public static let keyDeleted = SMBStatus(rawValue: 0xC000_017C)
    public static let noLogSpace = SMBStatus(rawValue: 0xC000_017D)
    public static let tooManySids = SMBStatus(rawValue: 0xC000_017E)
    public static let lmCrossEncryptionRequired = SMBStatus(rawValue: 0xC000_017F)
    public static let keyHasChildren = SMBStatus(rawValue: 0xC000_0180)
    public static let childMustBeVolatile = SMBStatus(rawValue: 0xC000_0181)
    public static let deviceConfigurationError = SMBStatus(rawValue: 0xC000_0182)
    public static let driverInternalError = SMBStatus(rawValue: 0xC000_0183)
    public static let invalidDeviceState = SMBStatus(rawValue: 0xC000_0184)
    public static let ioDeviceError = SMBStatus(rawValue: 0xC000_0185)
    public static let deviceProtocolError = SMBStatus(rawValue: 0xC000_0186)
    public static let backupController = SMBStatus(rawValue: 0xC000_0187)
    public static let logFileFull = SMBStatus(rawValue: 0xC000_0188)
    public static let tooLate = SMBStatus(rawValue: 0xC000_0189)
    public static let noTrustLsaSecret = SMBStatus(rawValue: 0xC000_018A)
    public static let noTrustSamAccount = SMBStatus(rawValue: 0xC000_018B)
    public static let trustedDomainFailure = SMBStatus(rawValue: 0xC000_018C)
    public static let trustedRelationshipFailure = SMBStatus(rawValue: 0xC000_018D)
    public static let eventlogFileCorrupt = SMBStatus(rawValue: 0xC000_018E)
    public static let eventlogCantStart = SMBStatus(rawValue: 0xC000_018F)
    public static let trustFailure = SMBStatus(rawValue: 0xC000_0190)
    public static let mutantLimitExceeded = SMBStatus(rawValue: 0xC000_0191)
    public static let netlogonNotStarted = SMBStatus(rawValue: 0xC000_0192)
    public static let accountExpired = SMBStatus(rawValue: 0xC000_0193)
    public static let possibleDeadlock = SMBStatus(rawValue: 0xC000_0194)
    public static let networkCredentialConflict = SMBStatus(rawValue: 0xC000_0195)
    public static let remoteSessionLimit = SMBStatus(rawValue: 0xC000_0196)
    public static let eventlogFileChanged = SMBStatus(rawValue: 0xC000_0197)
    public static let nologonInterdomainTrustAccount = SMBStatus(rawValue: 0xC000_0198)
    public static let nologonWorkstationTrustAccount = SMBStatus(rawValue: 0xC000_0199)
    public static let nologonServerTrustAccount = SMBStatus(rawValue: 0xC000_019A)
    public static let domainTrustInconsistent = SMBStatus(rawValue: 0xC000_019B)
    public static let fsDriverRequired = SMBStatus(rawValue: 0xC000_019C)
    public static let noUserSessionKey = SMBStatus(rawValue: 0xC000_0202)
    public static let userSessionDeleted = SMBStatus(rawValue: 0xC000_0203)
    public static let resourceLangNotFound = SMBStatus(rawValue: 0xC000_0204)
    public static let insuffServerResources = SMBStatus(rawValue: 0xC000_0205)
    public static let invalidBufferSize = SMBStatus(rawValue: 0xC000_0206)
    public static let invalidAddressComponent = SMBStatus(rawValue: 0xC000_0207)
    public static let invalidAddressWildcard = SMBStatus(rawValue: 0xC000_0208)
    public static let tooManyAddresses = SMBStatus(rawValue: 0xC000_0209)
    public static let addressAlreadyExists = SMBStatus(rawValue: 0xC000_020A)
    public static let addressClosed = SMBStatus(rawValue: 0xC000_020B)
    public static let connectionDisconnected = SMBStatus(rawValue: 0xC000_020C)
    public static let connectionReset = SMBStatus(rawValue: 0xC000_020D)
    public static let tooManyNodes = SMBStatus(rawValue: 0xC000_020E)
    public static let transactionAborted = SMBStatus(rawValue: 0xC000_020F)
    public static let transactionTimedOut = SMBStatus(rawValue: 0xC000_0210)
    public static let transactionNoRelease = SMBStatus(rawValue: 0xC000_0211)
    public static let transactionNoMatch = SMBStatus(rawValue: 0xC000_0212)
    public static let transactionResponded = SMBStatus(rawValue: 0xC000_0213)
    public static let transactionInvalidID = SMBStatus(rawValue: 0xC000_0214)
    public static let transactionInvalidType = SMBStatus(rawValue: 0xC000_0215)
    public static let notServerSession = SMBStatus(rawValue: 0xC000_0216)
    public static let notClientSession = SMBStatus(rawValue: 0xC000_0217)
    public static let cannotLoadRegistryFile = SMBStatus(rawValue: 0xC000_0218)
    public static let debugAttachFailed = SMBStatus(rawValue: 0xC000_0219)
    public static let systemProcessTerminated = SMBStatus(rawValue: 0xC000_021A)
    public static let dataNotAccepted = SMBStatus(rawValue: 0xC000_021B)
    public static let noBrowserServersFound = SMBStatus(rawValue: 0xC000_021C)
    public static let vdmHardError = SMBStatus(rawValue: 0xC000_021D)
    public static let driverCancelTimeout = SMBStatus(rawValue: 0xC000_021E)
    public static let replyMessageMismatch = SMBStatus(rawValue: 0xC000_021F)
    public static let mappedAlignment = SMBStatus(rawValue: 0xC000_0220)
    public static let imageChecksumMismatch = SMBStatus(rawValue: 0xC000_0221)
    public static let lostWritebehindData = SMBStatus(rawValue: 0xC000_0222)
    public static let clientServerParametersInvalid = SMBStatus(rawValue: 0xC000_0223)
    public static let passwordMustChange = SMBStatus(rawValue: 0xC000_0224)
    public static let notFound = SMBStatus(rawValue: 0xC000_0225)
    public static let notTinyStream = SMBStatus(rawValue: 0xC000_0226)
    public static let recoveryFailure = SMBStatus(rawValue: 0xC000_0227)
    public static let stackOverflowRead = SMBStatus(rawValue: 0xC000_0228)
    public static let failCheck = SMBStatus(rawValue: 0xC000_0229)
    public static let duplicateObjectid = SMBStatus(rawValue: 0xC000_022A)
    public static let objectidExists = SMBStatus(rawValue: 0xC000_022B)
    public static let convertToLarge = SMBStatus(rawValue: 0xC000_022C)
    public static let retry = SMBStatus(rawValue: 0xC000_022D)
    public static let foundOutOfScope = SMBStatus(rawValue: 0xC000_022E)
    public static let allocateBucket = SMBStatus(rawValue: 0xC000_022F)
    public static let propsetNotFound = SMBStatus(rawValue: 0xC000_0230)
    public static let marshallOverflow = SMBStatus(rawValue: 0xC000_0231)
    public static let invalidVariant = SMBStatus(rawValue: 0xC000_0232)
    public static let domainControllerNotFound = SMBStatus(rawValue: 0xC000_0233)
    public static let accountLockedOut = SMBStatus(rawValue: 0xC000_0234)
    public static let handleNotClosable = SMBStatus(rawValue: 0xC000_0235)
    public static let connectionRefused = SMBStatus(rawValue: 0xC000_0236)
    public static let gracefulDisconnect = SMBStatus(rawValue: 0xC000_0237)
    public static let addressAlreadyAssociated = SMBStatus(rawValue: 0xC000_0238)
    public static let addressNotAssociated = SMBStatus(rawValue: 0xC000_0239)
    public static let connectionInvalid = SMBStatus(rawValue: 0xC000_023A)
    public static let connectionActive = SMBStatus(rawValue: 0xC000_023B)
    public static let networkUnreachable = SMBStatus(rawValue: 0xC000_023C)
    public static let hostUnreachable = SMBStatus(rawValue: 0xC000_023D)
    public static let protocolUnreachable = SMBStatus(rawValue: 0xC000_023E)
    public static let portUnreachable = SMBStatus(rawValue: 0xC000_023F)
    public static let requestAborted = SMBStatus(rawValue: 0xC000_0240)
    public static let connectionAborted = SMBStatus(rawValue: 0xC000_0241)
    public static let badCompressionBuffer = SMBStatus(rawValue: 0xC000_0242)
    public static let userMappedFile = SMBStatus(rawValue: 0xC000_0243)
    public static let auditFailed = SMBStatus(rawValue: 0xC000_0244)
    public static let timerResolutionNotSet = SMBStatus(rawValue: 0xC000_0245)
    public static let connectionCountLimit = SMBStatus(rawValue: 0xC000_0246)
    public static let loginTimeRestriction = SMBStatus(rawValue: 0xC000_0247)
    public static let loginWkstaRestriction = SMBStatus(rawValue: 0xC000_0248)
    public static let imageMpUpMismatch = SMBStatus(rawValue: 0xC000_0249)
    public static let insufficientLogonInfo = SMBStatus(rawValue: 0xC000_0250)
    public static let badDllEntrypoint = SMBStatus(rawValue: 0xC000_0251)
    public static let badServiceEntrypoint = SMBStatus(rawValue: 0xC000_0252)
    public static let lpcReplyLost = SMBStatus(rawValue: 0xC000_0253)
    public static let ipAddressConflict1 = SMBStatus(rawValue: 0xC000_0254)
    public static let ipAddressConflict2 = SMBStatus(rawValue: 0xC000_0255)
    public static let registryQuotaLimit = SMBStatus(rawValue: 0xC000_0256)
    public static let pathNotCovered = SMBStatus(rawValue: 0xC000_0257)
    public static let noCallbackActive = SMBStatus(rawValue: 0xC000_0258)
    public static let licenseQuotaExceeded = SMBStatus(rawValue: 0xC000_0259)
    public static let pwdTooShort = SMBStatus(rawValue: 0xC000_025A)
    public static let pwdTooRecent = SMBStatus(rawValue: 0xC000_025B)
    public static let pwdHistoryConflict = SMBStatus(rawValue: 0xC000_025C)
    public static let plugplayNoDevice = SMBStatus(rawValue: 0xC000_025E)
    public static let unsupportedCompression = SMBStatus(rawValue: 0xC000_025F)
    public static let invalidHwProfile = SMBStatus(rawValue: 0xC000_0260)
    public static let invalidPlugplayDevicePath = SMBStatus(rawValue: 0xC000_0261)
    public static let driverOrdinalNotFound = SMBStatus(rawValue: 0xC000_0262)
    public static let driverEntrypointNotFound = SMBStatus(rawValue: 0xC000_0263)
    public static let resourceNotOwned = SMBStatus(rawValue: 0xC000_0264)
    public static let tooManyLinks = SMBStatus(rawValue: 0xC000_0265)
    public static let quotaListInconsistent = SMBStatus(rawValue: 0xC000_0266)
    public static let fileIsOffline = SMBStatus(rawValue: 0xC000_0267)
    public static let volumeDismounted = SMBStatus(rawValue: 0xC000_026E)
    public static let notAReparsePoint = SMBStatus(rawValue: 0xC000_0275)
    public static let ioReparseTagInvalid = SMBStatus(rawValue: 0xC000_0276)
    public static let ioReparseTagMismatch = SMBStatus(rawValue: 0xC000_0277)
    public static let ioReparseDataInvalid = SMBStatus(rawValue: 0xC000_0278)
    public static let ioReparseTagNotHandled = SMBStatus(rawValue: 0xC000_0279)
    public static let reparsePointNotResolved = SMBStatus(rawValue: 0xC000_0280)
    public static let directoryIsAReparsePoint = SMBStatus(rawValue: 0xC000_0281)
    public static let serverUnavailable = SMBStatus(rawValue: 0xC000_0466)
    public static let bufferOverflow = SMBStatus(rawValue: 0x8000_0005)
    public static let stoppedOnSymlink = SMBStatus(rawValue: 0x8000_002D)
    public static let notifyEnumDir = SMBStatus(rawValue: 0x0000_010C)

    /// All NTSTATUS values known to this version of SwiftSMB.
    public static let allKnown: [SMBStatus] = [
        .success,
        .shutdown,
        .pending,
        .smbBadFid,
        .noMoreFiles,
        .unsuccessful,
        .notImplemented,
        .invalidInfoClass,
        .infoLengthMismatch,
        .accessViolation,
        .inPageError,
        .pagefileQuota,
        .invalidHandle,
        .badInitialStack,
        .badInitialPc,
        .invalidCid,
        .timerNotCanceled,
        .invalidParameter,
        .noSuchDevice,
        .noSuchFile,
        .invalidDeviceRequest,
        .endOfFile,
        .wrongVolume,
        .noMediaInDevice,
        .unrecognizedMedia,
        .nonexistentSector,
        .moreProcessingRequired,
        .noMemory,
        .conflictingAddresses,
        .notMappedView,
        .unableToFreeVm,
        .unableToDeleteSection,
        .invalidSystemService,
        .illegalInstruction,
        .invalidLockSequence,
        .invalidViewSize,
        .invalidFileForSection,
        .alreadyCommitted,
        .accessDenied,
        .bufferTooSmall,
        .objectTypeMismatch,
        .noncontinuableException,
        .invalidDisposition,
        .unwind,
        .badStack,
        .invalidUnwindTarget,
        .notLocked,
        .parityError,
        .unableToDecommitVm,
        .notCommitted,
        .invalidPortAttributes,
        .portMessageTooLong,
        .invalidParameterMix,
        .invalidQuotaLower,
        .diskCorruptError,
        .objectNameInvalid,
        .objectNameNotFound,
        .objectNameCollision,
        .handleNotWaitable,
        .portDisconnected,
        .deviceAlreadyAttached,
        .objectPathInvalid,
        .objectPathNotFound,
        .objectPathSyntaxBad,
        .dataOverrun,
        .dataLateError,
        .dataError,
        .crcError,
        .sectionTooBig,
        .portConnectionRefused,
        .invalidPortHandle,
        .sharingViolation,
        .quotaExceeded,
        .invalidPageProtection,
        .mutantNotOwned,
        .semaphoreLimitExceeded,
        .portAlreadySet,
        .sectionNotImage,
        .suspendCountExceeded,
        .threadIsTerminating,
        .badWorkingSetLimit,
        .incompatibleFileMap,
        .sectionProtection,
        .easNotSupported,
        .eaTooLarge,
        .nonexistentEaEntry,
        .noEasOnFile,
        .eaCorruptError,
        .fileLockConflict,
        .lockNotGranted,
        .deletePending,
        .ctlFileNotSupported,
        .unknownRevision,
        .revisionMismatch,
        .invalidOwner,
        .invalidPrimaryGroup,
        .noImpersonationToken,
        .cantDisableMandatory,
        .noLogonServers,
        .noSuchLogonSession,
        .noSuchPrivilege,
        .privilegeNotHeld,
        .invalidAccountName,
        .userExists,
        .noSuchUser,
        .groupExists,
        .noSuchGroup,
        .memberInGroup,
        .memberNotInGroup,
        .lastAdmin,
        .wrongPassword,
        .illFormedPassword,
        .passwordRestriction,
        .logonFailure,
        .accountRestriction,
        .invalidLogonHours,
        .invalidWorkstation,
        .passwordExpired,
        .accountDisabled,
        .noneMapped,
        .tooManyLuidsRequested,
        .luidsExhausted,
        .invalidSubAuthority,
        .invalidAcl,
        .invalidSid,
        .invalidSecurityDescr,
        .procedureNotFound,
        .invalidImageFormat,
        .noToken,
        .badInheritanceAcl,
        .rangeNotLocked,
        .diskFull,
        .serverDisabled,
        .serverNotDisabled,
        .tooManyGuidsRequested,
        .guidsExhausted,
        .invalidIDAuthority,
        .agentsExhausted,
        .invalidVolumeLabel,
        .sectionNotExtended,
        .notMappedData,
        .resourceDataNotFound,
        .resourceTypeNotFound,
        .resourceNameNotFound,
        .arrayBoundsExceeded,
        .floatDenormalOperand,
        .floatDivideByZero,
        .floatInexactResult,
        .floatInvalidOperation,
        .floatOverflow,
        .floatStackCheck,
        .floatUnderflow,
        .integerDivideByZero,
        .integerOverflow,
        .privilegedInstruction,
        .tooManyPagingFiles,
        .fileInvalid,
        .allottedSpaceExceeded,
        .insufficientResources,
        .dfsExitPathFound,
        .deviceDataError,
        .deviceNotConnected,
        .devicePowerFailure,
        .freeVmNotAtBase,
        .memoryNotAllocated,
        .workingSetQuota,
        .mediaWriteProtected,
        .deviceNotReady,
        .invalidGroupAttributes,
        .badImpersonationLevel,
        .cantOpenAnonymous,
        .badValidationClass,
        .badTokenType,
        .badMasterBootRecord,
        .instructionMisalignment,
        .instanceNotAvailable,
        .pipeNotAvailable,
        .invalidPipeState,
        .pipeBusy,
        .illegalFunction,
        .pipeDisconnected,
        .pipeClosing,
        .pipeConnected,
        .pipeListening,
        .invalidReadMode,
        .ioTimeout,
        .fileForcedClosed,
        .profilingNotStarted,
        .profilingNotStopped,
        .couldNotInterpret,
        .fileIsADirectory,
        .notSupported,
        .remoteNotListening,
        .duplicateName,
        .badNetworkPath,
        .networkBusy,
        .deviceDoesNotExist,
        .tooManyCommands,
        .adapterHardwareError,
        .invalidNetworkResponse,
        .unexpectedNetworkError,
        .badRemoteAdapter,
        .printQueueFull,
        .noSpoolSpace,
        .printCancelled,
        .networkNameDeleted,
        .networkAccessDenied,
        .badDeviceType,
        .badNetworkName,
        .tooManyNames,
        .tooManySessions,
        .sharingPaused,
        .requestNotAccepted,
        .redirectorPaused,
        .netWriteFault,
        .profilingAtLimit,
        .notSameDevice,
        .fileRenamed,
        .virtualCircuitClosed,
        .noSecurityOnObject,
        .cantWait,
        .pipeEmpty,
        .cantAccessDomainInfo,
        .cantTerminateSelf,
        .invalidServerState,
        .invalidDomainState,
        .invalidDomainRole,
        .noSuchDomain,
        .domainExists,
        .domainLimitExceeded,
        .oplockNotGranted,
        .invalidOplockProtocol,
        .internalDbCorruption,
        .internalError,
        .genericNotMapped,
        .badDescriptorFormat,
        .invalidUserBuffer,
        .unexpectedIoError,
        .unexpectedMmCreateErr,
        .unexpectedMmMapError,
        .unexpectedMmExtendErr,
        .notLogonProcess,
        .logonSessionExists,
        .invalidParameter1,
        .invalidParameter2,
        .invalidParameter3,
        .invalidParameter4,
        .invalidParameter5,
        .invalidParameter6,
        .invalidParameter7,
        .invalidParameter8,
        .invalidParameter9,
        .invalidParameter10,
        .invalidParameter11,
        .invalidParameter12,
        .redirectorNotStarted,
        .redirectorStarted,
        .stackOverflow,
        .noSuchPackage,
        .badFunctionTable,
        .directoryNotEmpty,
        .fileCorruptError,
        .notADirectory,
        .badLogonSessionState,
        .logonSessionCollision,
        .nameTooLong,
        .filesOpen,
        .connectionInUse,
        .messageNotFound,
        .processIsTerminating,
        .invalidLogonType,
        .noGuidTranslation,
        .cannotImpersonate,
        .imageAlreadyLoaded,
        .abiosNotPresent,
        .abiosLidNotExist,
        .abiosLidAlreadyOwned,
        .abiosNotLidOwner,
        .abiosInvalidCommand,
        .abiosInvalidLid,
        .abiosSelectorNotAvailable,
        .abiosInvalidSelector,
        .noLdt,
        .invalidLdtSize,
        .invalidLdtOffset,
        .invalidLdtDescriptor,
        .invalidImageNeFormat,
        .rxactInvalidState,
        .rxactCommitFailure,
        .mappedFileSizeZero,
        .tooManyOpenedFiles,
        .cancelled,
        .cannotDelete,
        .invalidComputerName,
        .fileDeleted,
        .specialAccount,
        .specialGroup,
        .specialUser,
        .membersPrimaryGroup,
        .fileClosed,
        .tooManyThreads,
        .threadNotInProcess,
        .tokenAlreadyInUse,
        .pagefileQuotaExceeded,
        .commitmentLimit,
        .invalidImageLeFormat,
        .invalidImageNotMz,
        .invalidImageProtect,
        .invalidImageWin16,
        .logonServerConflict,
        .timeDifferenceAtDc,
        .synchronizationRequired,
        .dllNotFound,
        .openFailed,
        .ioPrivilegeFailed,
        .ordinalNotFound,
        .entrypointNotFound,
        .controlCExit,
        .localDisconnect,
        .remoteDisconnect,
        .remoteResources,
        .linkFailed,
        .linkTimeout,
        .invalidConnection,
        .invalidAddress,
        .dllInitFailed,
        .missingSystemfile,
        .unhandledException,
        .appInitFailure,
        .pagefileCreateFailed,
        .noPagefile,
        .invalidLevel,
        .wrongPasswordCore,
        .illegalFloatContext,
        .pipeBroken,
        .registryCorrupt,
        .registryIoFailed,
        .noEventPair,
        .unrecognizedVolume,
        .serialNoDeviceInited,
        .noSuchAlias,
        .memberNotInAlias,
        .memberInAlias,
        .aliasExists,
        .logonNotGranted,
        .tooManySecrets,
        .secretTooLong,
        .internalDbError,
        .fullscreenMode,
        .tooManyContextIDs,
        .logonTypeNotGranted,
        .notRegistryFile,
        .ntCrossEncryptionRequired,
        .domainCtrlrConfigError,
        .ftMissingMember,
        .illFormedServiceEntry,
        .illegalCharacter,
        .unmappableCharacter,
        .undefinedCharacter,
        .floppyVolume,
        .floppyIDMarkNotFound,
        .floppyWrongCylinder,
        .floppyUnknownError,
        .floppyBadRegisters,
        .diskRecalibrateFailed,
        .diskOperationFailed,
        .diskResetFailed,
        .sharedIrqBusy,
        .ftOrphaning,
        .partitionFailure,
        .invalidBlockLength,
        .deviceNotPartitioned,
        .unableToLockMedia,
        .unableToUnloadMedia,
        .eomOverflow,
        .noMedia,
        .noSuchMember,
        .invalidMember,
        .keyDeleted,
        .noLogSpace,
        .tooManySids,
        .lmCrossEncryptionRequired,
        .keyHasChildren,
        .childMustBeVolatile,
        .deviceConfigurationError,
        .driverInternalError,
        .invalidDeviceState,
        .ioDeviceError,
        .deviceProtocolError,
        .backupController,
        .logFileFull,
        .tooLate,
        .noTrustLsaSecret,
        .noTrustSamAccount,
        .trustedDomainFailure,
        .trustedRelationshipFailure,
        .eventlogFileCorrupt,
        .eventlogCantStart,
        .trustFailure,
        .mutantLimitExceeded,
        .netlogonNotStarted,
        .accountExpired,
        .possibleDeadlock,
        .networkCredentialConflict,
        .remoteSessionLimit,
        .eventlogFileChanged,
        .nologonInterdomainTrustAccount,
        .nologonWorkstationTrustAccount,
        .nologonServerTrustAccount,
        .domainTrustInconsistent,
        .fsDriverRequired,
        .noUserSessionKey,
        .userSessionDeleted,
        .resourceLangNotFound,
        .insuffServerResources,
        .invalidBufferSize,
        .invalidAddressComponent,
        .invalidAddressWildcard,
        .tooManyAddresses,
        .addressAlreadyExists,
        .addressClosed,
        .connectionDisconnected,
        .connectionReset,
        .tooManyNodes,
        .transactionAborted,
        .transactionTimedOut,
        .transactionNoRelease,
        .transactionNoMatch,
        .transactionResponded,
        .transactionInvalidID,
        .transactionInvalidType,
        .notServerSession,
        .notClientSession,
        .cannotLoadRegistryFile,
        .debugAttachFailed,
        .systemProcessTerminated,
        .dataNotAccepted,
        .noBrowserServersFound,
        .vdmHardError,
        .driverCancelTimeout,
        .replyMessageMismatch,
        .mappedAlignment,
        .imageChecksumMismatch,
        .lostWritebehindData,
        .clientServerParametersInvalid,
        .passwordMustChange,
        .notFound,
        .notTinyStream,
        .recoveryFailure,
        .stackOverflowRead,
        .failCheck,
        .duplicateObjectid,
        .objectidExists,
        .convertToLarge,
        .retry,
        .foundOutOfScope,
        .allocateBucket,
        .propsetNotFound,
        .marshallOverflow,
        .invalidVariant,
        .domainControllerNotFound,
        .accountLockedOut,
        .handleNotClosable,
        .connectionRefused,
        .gracefulDisconnect,
        .addressAlreadyAssociated,
        .addressNotAssociated,
        .connectionInvalid,
        .connectionActive,
        .networkUnreachable,
        .hostUnreachable,
        .protocolUnreachable,
        .portUnreachable,
        .requestAborted,
        .connectionAborted,
        .badCompressionBuffer,
        .userMappedFile,
        .auditFailed,
        .timerResolutionNotSet,
        .connectionCountLimit,
        .loginTimeRestriction,
        .loginWkstaRestriction,
        .imageMpUpMismatch,
        .insufficientLogonInfo,
        .badDllEntrypoint,
        .badServiceEntrypoint,
        .lpcReplyLost,
        .ipAddressConflict1,
        .ipAddressConflict2,
        .registryQuotaLimit,
        .pathNotCovered,
        .noCallbackActive,
        .licenseQuotaExceeded,
        .pwdTooShort,
        .pwdTooRecent,
        .pwdHistoryConflict,
        .plugplayNoDevice,
        .unsupportedCompression,
        .invalidHwProfile,
        .invalidPlugplayDevicePath,
        .driverOrdinalNotFound,
        .driverEntrypointNotFound,
        .resourceNotOwned,
        .tooManyLinks,
        .quotaListInconsistent,
        .fileIsOffline,
        .volumeDismounted,
        .notAReparsePoint,
        .ioReparseTagInvalid,
        .ioReparseTagMismatch,
        .ioReparseDataInvalid,
        .ioReparseTagNotHandled,
        .reparsePointNotResolved,
        .directoryIsAReparsePoint,
        .serverUnavailable,
        .bufferOverflow,
        .stoppedOnSymlink,
        .notifyEnumDir,
    ]

    /// Lookup table from raw NTSTATUS value to symbolic name.
    private static let knownNames: [UInt32: String] = [
        0x0000_0000: "SMB2_STATUS_SUCCESS",
        0xFFFF_FFFF: "SMB2_STATUS_SHUTDOWN",
        0x0000_0103: "SMB2_STATUS_PENDING",
        0x0006_0001: "SMB2_STATUS_SMB_BAD_FID",
        0x8000_0006: "SMB2_STATUS_NO_MORE_FILES",
        0xC000_0001: "SMB2_STATUS_UNSUCCESSFUL",
        0xC000_0002: "SMB2_STATUS_NOT_IMPLEMENTED",
        0xC000_0003: "SMB2_STATUS_INVALID_INFO_CLASS",
        0xC000_0004: "SMB2_STATUS_INFO_LENGTH_MISMATCH",
        0xC000_0005: "SMB2_STATUS_ACCESS_VIOLATION",
        0xC000_0006: "SMB2_STATUS_IN_PAGE_ERROR",
        0xC000_0007: "SMB2_STATUS_PAGEFILE_QUOTA",
        0xC000_0008: "SMB2_STATUS_INVALID_HANDLE",
        0xC000_0009: "SMB2_STATUS_BAD_INITIAL_STACK",
        0xC000_000A: "SMB2_STATUS_BAD_INITIAL_PC",
        0xC000_000B: "SMB2_STATUS_INVALID_CID",
        0xC000_000C: "SMB2_STATUS_TIMER_NOT_CANCELED",
        0xC000_000D: "SMB2_STATUS_INVALID_PARAMETER",
        0xC000_000E: "SMB2_STATUS_NO_SUCH_DEVICE",
        0xC000_000F: "SMB2_STATUS_NO_SUCH_FILE",
        0xC000_0010: "SMB2_STATUS_INVALID_DEVICE_REQUEST",
        0xC000_0011: "SMB2_STATUS_END_OF_FILE",
        0xC000_0012: "SMB2_STATUS_WRONG_VOLUME",
        0xC000_0013: "SMB2_STATUS_NO_MEDIA_IN_DEVICE",
        0xC000_0014: "SMB2_STATUS_UNRECOGNIZED_MEDIA",
        0xC000_0015: "SMB2_STATUS_NONEXISTENT_SECTOR",
        0xC000_0016: "SMB2_STATUS_MORE_PROCESSING_REQUIRED",
        0xC000_0017: "SMB2_STATUS_NO_MEMORY",
        0xC000_0018: "SMB2_STATUS_CONFLICTING_ADDRESSES",
        0xC000_0019: "SMB2_STATUS_NOT_MAPPED_VIEW",
        0xC000_001A: "SMB2_STATUS_UNABLE_TO_FREE_VM",
        0xC000_001B: "SMB2_STATUS_UNABLE_TO_DELETE_SECTION",
        0xC000_001C: "SMB2_STATUS_INVALID_SYSTEM_SERVICE",
        0xC000_001D: "SMB2_STATUS_ILLEGAL_INSTRUCTION",
        0xC000_001E: "SMB2_STATUS_INVALID_LOCK_SEQUENCE",
        0xC000_001F: "SMB2_STATUS_INVALID_VIEW_SIZE",
        0xC000_0020: "SMB2_STATUS_INVALID_FILE_FOR_SECTION",
        0xC000_0021: "SMB2_STATUS_ALREADY_COMMITTED",
        0xC000_0022: "SMB2_STATUS_ACCESS_DENIED",
        0xC000_0023: "SMB2_STATUS_BUFFER_TOO_SMALL",
        0xC000_0024: "SMB2_STATUS_OBJECT_TYPE_MISMATCH",
        0xC000_0025: "SMB2_STATUS_NONCONTINUABLE_EXCEPTION",
        0xC000_0026: "SMB2_STATUS_INVALID_DISPOSITION",
        0xC000_0027: "SMB2_STATUS_UNWIND",
        0xC000_0028: "SMB2_STATUS_BAD_STACK",
        0xC000_0029: "SMB2_STATUS_INVALID_UNWIND_TARGET",
        0xC000_002A: "SMB2_STATUS_NOT_LOCKED",
        0xC000_002B: "SMB2_STATUS_PARITY_ERROR",
        0xC000_002C: "SMB2_STATUS_UNABLE_TO_DECOMMIT_VM",
        0xC000_002D: "SMB2_STATUS_NOT_COMMITTED",
        0xC000_002E: "SMB2_STATUS_INVALID_PORT_ATTRIBUTES",
        0xC000_002F: "SMB2_STATUS_PORT_MESSAGE_TOO_LONG",
        0xC000_0030: "SMB2_STATUS_INVALID_PARAMETER_MIX",
        0xC000_0031: "SMB2_STATUS_INVALID_QUOTA_LOWER",
        0xC000_0032: "SMB2_STATUS_DISK_CORRUPT_ERROR",
        0xC000_0033: "SMB2_STATUS_OBJECT_NAME_INVALID",
        0xC000_0034: "SMB2_STATUS_OBJECT_NAME_NOT_FOUND",
        0xC000_0035: "SMB2_STATUS_OBJECT_NAME_COLLISION",
        0xC000_0036: "SMB2_STATUS_HANDLE_NOT_WAITABLE",
        0xC000_0037: "SMB2_STATUS_PORT_DISCONNECTED",
        0xC000_0038: "SMB2_STATUS_DEVICE_ALREADY_ATTACHED",
        0xC000_0039: "SMB2_STATUS_OBJECT_PATH_INVALID",
        0xC000_003A: "SMB2_STATUS_OBJECT_PATH_NOT_FOUND",
        0xC000_003B: "SMB2_STATUS_OBJECT_PATH_SYNTAX_BAD",
        0xC000_003C: "SMB2_STATUS_DATA_OVERRUN",
        0xC000_003D: "SMB2_STATUS_DATA_LATE_ERROR",
        0xC000_003E: "SMB2_STATUS_DATA_ERROR",
        0xC000_003F: "SMB2_STATUS_CRC_ERROR",
        0xC000_0040: "SMB2_STATUS_SECTION_TOO_BIG",
        0xC000_0041: "SMB2_STATUS_PORT_CONNECTION_REFUSED",
        0xC000_0042: "SMB2_STATUS_INVALID_PORT_HANDLE",
        0xC000_0043: "SMB2_STATUS_SHARING_VIOLATION",
        0xC000_0044: "SMB2_STATUS_QUOTA_EXCEEDED",
        0xC000_0045: "SMB2_STATUS_INVALID_PAGE_PROTECTION",
        0xC000_0046: "SMB2_STATUS_MUTANT_NOT_OWNED",
        0xC000_0047: "SMB2_STATUS_SEMAPHORE_LIMIT_EXCEEDED",
        0xC000_0048: "SMB2_STATUS_PORT_ALREADY_SET",
        0xC000_0049: "SMB2_STATUS_SECTION_NOT_IMAGE",
        0xC000_004A: "SMB2_STATUS_SUSPEND_COUNT_EXCEEDED",
        0xC000_004B: "SMB2_STATUS_THREAD_IS_TERMINATING",
        0xC000_004C: "SMB2_STATUS_BAD_WORKING_SET_LIMIT",
        0xC000_004D: "SMB2_STATUS_INCOMPATIBLE_FILE_MAP",
        0xC000_004E: "SMB2_STATUS_SECTION_PROTECTION",
        0xC000_004F: "SMB2_STATUS_EAS_NOT_SUPPORTED",
        0xC000_0050: "SMB2_STATUS_EA_TOO_LARGE",
        0xC000_0051: "SMB2_STATUS_NONEXISTENT_EA_ENTRY",
        0xC000_0052: "SMB2_STATUS_NO_EAS_ON_FILE",
        0xC000_0053: "SMB2_STATUS_EA_CORRUPT_ERROR",
        0xC000_0054: "SMB2_STATUS_FILE_LOCK_CONFLICT",
        0xC000_0055: "SMB2_STATUS_LOCK_NOT_GRANTED",
        0xC000_0056: "SMB2_STATUS_DELETE_PENDING",
        0xC000_0057: "SMB2_STATUS_CTL_FILE_NOT_SUPPORTED",
        0xC000_0058: "SMB2_STATUS_UNKNOWN_REVISION",
        0xC000_0059: "SMB2_STATUS_REVISION_MISMATCH",
        0xC000_005A: "SMB2_STATUS_INVALID_OWNER",
        0xC000_005B: "SMB2_STATUS_INVALID_PRIMARY_GROUP",
        0xC000_005C: "SMB2_STATUS_NO_IMPERSONATION_TOKEN",
        0xC000_005D: "SMB2_STATUS_CANT_DISABLE_MANDATORY",
        0xC000_005E: "SMB2_STATUS_NO_LOGON_SERVERS",
        0xC000_005F: "SMB2_STATUS_NO_SUCH_LOGON_SESSION",
        0xC000_0060: "SMB2_STATUS_NO_SUCH_PRIVILEGE",
        0xC000_0061: "SMB2_STATUS_PRIVILEGE_NOT_HELD",
        0xC000_0062: "SMB2_STATUS_INVALID_ACCOUNT_NAME",
        0xC000_0063: "SMB2_STATUS_USER_EXISTS",
        0xC000_0064: "SMB2_STATUS_NO_SUCH_USER",
        0xC000_0065: "SMB2_STATUS_GROUP_EXISTS",
        0xC000_0066: "SMB2_STATUS_NO_SUCH_GROUP",
        0xC000_0067: "SMB2_STATUS_MEMBER_IN_GROUP",
        0xC000_0068: "SMB2_STATUS_MEMBER_NOT_IN_GROUP",
        0xC000_0069: "SMB2_STATUS_LAST_ADMIN",
        0xC000_006A: "SMB2_STATUS_WRONG_PASSWORD",
        0xC000_006B: "SMB2_STATUS_ILL_FORMED_PASSWORD",
        0xC000_006C: "SMB2_STATUS_PASSWORD_RESTRICTION",
        0xC000_006D: "SMB2_STATUS_LOGON_FAILURE",
        0xC000_006E: "SMB2_STATUS_ACCOUNT_RESTRICTION",
        0xC000_006F: "SMB2_STATUS_INVALID_LOGON_HOURS",
        0xC000_0070: "SMB2_STATUS_INVALID_WORKSTATION",
        0xC000_0071: "SMB2_STATUS_PASSWORD_EXPIRED",
        0xC000_0072: "SMB2_STATUS_ACCOUNT_DISABLED",
        0xC000_0073: "SMB2_STATUS_NONE_MAPPED",
        0xC000_0074: "SMB2_STATUS_TOO_MANY_LUIDS_REQUESTED",
        0xC000_0075: "SMB2_STATUS_LUIDS_EXHAUSTED",
        0xC000_0076: "SMB2_STATUS_INVALID_SUB_AUTHORITY",
        0xC000_0077: "SMB2_STATUS_INVALID_ACL",
        0xC000_0078: "SMB2_STATUS_INVALID_SID",
        0xC000_0079: "SMB2_STATUS_INVALID_SECURITY_DESCR",
        0xC000_007A: "SMB2_STATUS_PROCEDURE_NOT_FOUND",
        0xC000_007B: "SMB2_STATUS_INVALID_IMAGE_FORMAT",
        0xC000_007C: "SMB2_STATUS_NO_TOKEN",
        0xC000_007D: "SMB2_STATUS_BAD_INHERITANCE_ACL",
        0xC000_007E: "SMB2_STATUS_RANGE_NOT_LOCKED",
        0xC000_007F: "SMB2_STATUS_DISK_FULL",
        0xC000_0080: "SMB2_STATUS_SERVER_DISABLED",
        0xC000_0081: "SMB2_STATUS_SERVER_NOT_DISABLED",
        0xC000_0082: "SMB2_STATUS_TOO_MANY_GUIDS_REQUESTED",
        0xC000_0083: "SMB2_STATUS_GUIDS_EXHAUSTED",
        0xC000_0084: "SMB2_STATUS_INVALID_ID_AUTHORITY",
        0xC000_0085: "SMB2_STATUS_AGENTS_EXHAUSTED",
        0xC000_0086: "SMB2_STATUS_INVALID_VOLUME_LABEL",
        0xC000_0087: "SMB2_STATUS_SECTION_NOT_EXTENDED",
        0xC000_0088: "SMB2_STATUS_NOT_MAPPED_DATA",
        0xC000_0089: "SMB2_STATUS_RESOURCE_DATA_NOT_FOUND",
        0xC000_008A: "SMB2_STATUS_RESOURCE_TYPE_NOT_FOUND",
        0xC000_008B: "SMB2_STATUS_RESOURCE_NAME_NOT_FOUND",
        0xC000_008C: "SMB2_STATUS_ARRAY_BOUNDS_EXCEEDED",
        0xC000_008D: "SMB2_STATUS_FLOAT_DENORMAL_OPERAND",
        0xC000_008E: "SMB2_STATUS_FLOAT_DIVIDE_BY_ZERO",
        0xC000_008F: "SMB2_STATUS_FLOAT_INEXACT_RESULT",
        0xC000_0090: "SMB2_STATUS_FLOAT_INVALID_OPERATION",
        0xC000_0091: "SMB2_STATUS_FLOAT_OVERFLOW",
        0xC000_0092: "SMB2_STATUS_FLOAT_STACK_CHECK",
        0xC000_0093: "SMB2_STATUS_FLOAT_UNDERFLOW",
        0xC000_0094: "SMB2_STATUS_INTEGER_DIVIDE_BY_ZERO",
        0xC000_0095: "SMB2_STATUS_INTEGER_OVERFLOW",
        0xC000_0096: "SMB2_STATUS_PRIVILEGED_INSTRUCTION",
        0xC000_0097: "SMB2_STATUS_TOO_MANY_PAGING_FILES",
        0xC000_0098: "SMB2_STATUS_FILE_INVALID",
        0xC000_0099: "SMB2_STATUS_ALLOTTED_SPACE_EXCEEDED",
        0xC000_009A: "SMB2_STATUS_INSUFFICIENT_RESOURCES",
        0xC000_009B: "SMB2_STATUS_DFS_EXIT_PATH_FOUND",
        0xC000_009C: "SMB2_STATUS_DEVICE_DATA_ERROR",
        0xC000_009D: "SMB2_STATUS_DEVICE_NOT_CONNECTED",
        0xC000_009E: "SMB2_STATUS_DEVICE_POWER_FAILURE",
        0xC000_009F: "SMB2_STATUS_FREE_VM_NOT_AT_BASE",
        0xC000_00A0: "SMB2_STATUS_MEMORY_NOT_ALLOCATED",
        0xC000_00A1: "SMB2_STATUS_WORKING_SET_QUOTA",
        0xC000_00A2: "SMB2_STATUS_MEDIA_WRITE_PROTECTED",
        0xC000_00A3: "SMB2_STATUS_DEVICE_NOT_READY",
        0xC000_00A4: "SMB2_STATUS_INVALID_GROUP_ATTRIBUTES",
        0xC000_00A5: "SMB2_STATUS_BAD_IMPERSONATION_LEVEL",
        0xC000_00A6: "SMB2_STATUS_CANT_OPEN_ANONYMOUS",
        0xC000_00A7: "SMB2_STATUS_BAD_VALIDATION_CLASS",
        0xC000_00A8: "SMB2_STATUS_BAD_TOKEN_TYPE",
        0xC000_00A9: "SMB2_STATUS_BAD_MASTER_BOOT_RECORD",
        0xC000_00AA: "SMB2_STATUS_INSTRUCTION_MISALIGNMENT",
        0xC000_00AB: "SMB2_STATUS_INSTANCE_NOT_AVAILABLE",
        0xC000_00AC: "SMB2_STATUS_PIPE_NOT_AVAILABLE",
        0xC000_00AD: "SMB2_STATUS_INVALID_PIPE_STATE",
        0xC000_00AE: "SMB2_STATUS_PIPE_BUSY",
        0xC000_00AF: "SMB2_STATUS_ILLEGAL_FUNCTION",
        0xC000_00B0: "SMB2_STATUS_PIPE_DISCONNECTED",
        0xC000_00B1: "SMB2_STATUS_PIPE_CLOSING",
        0xC000_00B2: "SMB2_STATUS_PIPE_CONNECTED",
        0xC000_00B3: "SMB2_STATUS_PIPE_LISTENING",
        0xC000_00B4: "SMB2_STATUS_INVALID_READ_MODE",
        0xC000_00B5: "SMB2_STATUS_IO_TIMEOUT",
        0xC000_00B6: "SMB2_STATUS_FILE_FORCED_CLOSED",
        0xC000_00B7: "SMB2_STATUS_PROFILING_NOT_STARTED",
        0xC000_00B8: "SMB2_STATUS_PROFILING_NOT_STOPPED",
        0xC000_00B9: "SMB2_STATUS_COULD_NOT_INTERPRET",
        0xC000_00BA: "SMB2_STATUS_FILE_IS_A_DIRECTORY",
        0xC000_00BB: "SMB2_STATUS_NOT_SUPPORTED",
        0xC000_00BC: "SMB2_STATUS_REMOTE_NOT_LISTENING",
        0xC000_00BD: "SMB2_STATUS_DUPLICATE_NAME",
        0xC000_00BE: "SMB2_STATUS_BAD_NETWORK_PATH",
        0xC000_00BF: "SMB2_STATUS_NETWORK_BUSY",
        0xC000_00C0: "SMB2_STATUS_DEVICE_DOES_NOT_EXIST",
        0xC000_00C1: "SMB2_STATUS_TOO_MANY_COMMANDS",
        0xC000_00C2: "SMB2_STATUS_ADAPTER_HARDWARE_ERROR",
        0xC000_00C3: "SMB2_STATUS_INVALID_NETWORK_RESPONSE",
        0xC000_00C4: "SMB2_STATUS_UNEXPECTED_NETWORK_ERROR",
        0xC000_00C5: "SMB2_STATUS_BAD_REMOTE_ADAPTER",
        0xC000_00C6: "SMB2_STATUS_PRINT_QUEUE_FULL",
        0xC000_00C7: "SMB2_STATUS_NO_SPOOL_SPACE",
        0xC000_00C8: "SMB2_STATUS_PRINT_CANCELLED",
        0xC000_00C9: "SMB2_STATUS_NETWORK_NAME_DELETED",
        0xC000_00CA: "SMB2_STATUS_NETWORK_ACCESS_DENIED",
        0xC000_00CB: "SMB2_STATUS_BAD_DEVICE_TYPE",
        0xC000_00CC: "SMB2_STATUS_BAD_NETWORK_NAME",
        0xC000_00CD: "SMB2_STATUS_TOO_MANY_NAMES",
        0xC000_00CE: "SMB2_STATUS_TOO_MANY_SESSIONS",
        0xC000_00CF: "SMB2_STATUS_SHARING_PAUSED",
        0xC000_00D0: "SMB2_STATUS_REQUEST_NOT_ACCEPTED",
        0xC000_00D1: "SMB2_STATUS_REDIRECTOR_PAUSED",
        0xC000_00D2: "SMB2_STATUS_NET_WRITE_FAULT",
        0xC000_00D3: "SMB2_STATUS_PROFILING_AT_LIMIT",
        0xC000_00D4: "SMB2_STATUS_NOT_SAME_DEVICE",
        0xC000_00D5: "SMB2_STATUS_FILE_RENAMED",
        0xC000_00D6: "SMB2_STATUS_VIRTUAL_CIRCUIT_CLOSED",
        0xC000_00D7: "SMB2_STATUS_NO_SECURITY_ON_OBJECT",
        0xC000_00D8: "SMB2_STATUS_CANT_WAIT",
        0xC000_00D9: "SMB2_STATUS_PIPE_EMPTY",
        0xC000_00DA: "SMB2_STATUS_CANT_ACCESS_DOMAIN_INFO",
        0xC000_00DB: "SMB2_STATUS_CANT_TERMINATE_SELF",
        0xC000_00DC: "SMB2_STATUS_INVALID_SERVER_STATE",
        0xC000_00DD: "SMB2_STATUS_INVALID_DOMAIN_STATE",
        0xC000_00DE: "SMB2_STATUS_INVALID_DOMAIN_ROLE",
        0xC000_00DF: "SMB2_STATUS_NO_SUCH_DOMAIN",
        0xC000_00E0: "SMB2_STATUS_DOMAIN_EXISTS",
        0xC000_00E1: "SMB2_STATUS_DOMAIN_LIMIT_EXCEEDED",
        0xC000_00E2: "SMB2_STATUS_OPLOCK_NOT_GRANTED",
        0xC000_00E3: "SMB2_STATUS_INVALID_OPLOCK_PROTOCOL",
        0xC000_00E4: "SMB2_STATUS_INTERNAL_DB_CORRUPTION",
        0xC000_00E5: "SMB2_STATUS_INTERNAL_ERROR",
        0xC000_00E6: "SMB2_STATUS_GENERIC_NOT_MAPPED",
        0xC000_00E7: "SMB2_STATUS_BAD_DESCRIPTOR_FORMAT",
        0xC000_00E8: "SMB2_STATUS_INVALID_USER_BUFFER",
        0xC000_00E9: "SMB2_STATUS_UNEXPECTED_IO_ERROR",
        0xC000_00EA: "SMB2_STATUS_UNEXPECTED_MM_CREATE_ERR",
        0xC000_00EB: "SMB2_STATUS_UNEXPECTED_MM_MAP_ERROR",
        0xC000_00EC: "SMB2_STATUS_UNEXPECTED_MM_EXTEND_ERR",
        0xC000_00ED: "SMB2_STATUS_NOT_LOGON_PROCESS",
        0xC000_00EE: "SMB2_STATUS_LOGON_SESSION_EXISTS",
        0xC000_00EF: "SMB2_STATUS_INVALID_PARAMETER_1",
        0xC000_00F0: "SMB2_STATUS_INVALID_PARAMETER_2",
        0xC000_00F1: "SMB2_STATUS_INVALID_PARAMETER_3",
        0xC000_00F2: "SMB2_STATUS_INVALID_PARAMETER_4",
        0xC000_00F3: "SMB2_STATUS_INVALID_PARAMETER_5",
        0xC000_00F4: "SMB2_STATUS_INVALID_PARAMETER_6",
        0xC000_00F5: "SMB2_STATUS_INVALID_PARAMETER_7",
        0xC000_00F6: "SMB2_STATUS_INVALID_PARAMETER_8",
        0xC000_00F7: "SMB2_STATUS_INVALID_PARAMETER_9",
        0xC000_00F8: "SMB2_STATUS_INVALID_PARAMETER_10",
        0xC000_00F9: "SMB2_STATUS_INVALID_PARAMETER_11",
        0xC000_00FA: "SMB2_STATUS_INVALID_PARAMETER_12",
        0xC000_00FB: "SMB2_STATUS_REDIRECTOR_NOT_STARTED",
        0xC000_00FC: "SMB2_STATUS_REDIRECTOR_STARTED",
        0xC000_00FD: "SMB2_STATUS_STACK_OVERFLOW",
        0xC000_00FE: "SMB2_STATUS_NO_SUCH_PACKAGE",
        0xC000_00FF: "SMB2_STATUS_BAD_FUNCTION_TABLE",
        0xC000_0101: "SMB2_STATUS_DIRECTORY_NOT_EMPTY",
        0xC000_0102: "SMB2_STATUS_FILE_CORRUPT_ERROR",
        0xC000_0103: "SMB2_STATUS_NOT_A_DIRECTORY",
        0xC000_0104: "SMB2_STATUS_BAD_LOGON_SESSION_STATE",
        0xC000_0105: "SMB2_STATUS_LOGON_SESSION_COLLISION",
        0xC000_0106: "SMB2_STATUS_NAME_TOO_LONG",
        0xC000_0107: "SMB2_STATUS_FILES_OPEN",
        0xC000_0108: "SMB2_STATUS_CONNECTION_IN_USE",
        0xC000_0109: "SMB2_STATUS_MESSAGE_NOT_FOUND",
        0xC000_010A: "SMB2_STATUS_PROCESS_IS_TERMINATING",
        0xC000_010B: "SMB2_STATUS_INVALID_LOGON_TYPE",
        0xC000_010C: "SMB2_STATUS_NO_GUID_TRANSLATION",
        0xC000_010D: "SMB2_STATUS_CANNOT_IMPERSONATE",
        0xC000_010E: "SMB2_STATUS_IMAGE_ALREADY_LOADED",
        0xC000_010F: "SMB2_STATUS_ABIOS_NOT_PRESENT",
        0xC000_0110: "SMB2_STATUS_ABIOS_LID_NOT_EXIST",
        0xC000_0111: "SMB2_STATUS_ABIOS_LID_ALREADY_OWNED",
        0xC000_0112: "SMB2_STATUS_ABIOS_NOT_LID_OWNER",
        0xC000_0113: "SMB2_STATUS_ABIOS_INVALID_COMMAND",
        0xC000_0114: "SMB2_STATUS_ABIOS_INVALID_LID",
        0xC000_0115: "SMB2_STATUS_ABIOS_SELECTOR_NOT_AVAILABLE",
        0xC000_0116: "SMB2_STATUS_ABIOS_INVALID_SELECTOR",
        0xC000_0117: "SMB2_STATUS_NO_LDT",
        0xC000_0118: "SMB2_STATUS_INVALID_LDT_SIZE",
        0xC000_0119: "SMB2_STATUS_INVALID_LDT_OFFSET",
        0xC000_011A: "SMB2_STATUS_INVALID_LDT_DESCRIPTOR",
        0xC000_011B: "SMB2_STATUS_INVALID_IMAGE_NE_FORMAT",
        0xC000_011C: "SMB2_STATUS_RXACT_INVALID_STATE",
        0xC000_011D: "SMB2_STATUS_RXACT_COMMIT_FAILURE",
        0xC000_011E: "SMB2_STATUS_MAPPED_FILE_SIZE_ZERO",
        0xC000_011F: "SMB2_STATUS_TOO_MANY_OPENED_FILES",
        0xC000_0120: "SMB2_STATUS_CANCELLED",
        0xC000_0121: "SMB2_STATUS_CANNOT_DELETE",
        0xC000_0122: "SMB2_STATUS_INVALID_COMPUTER_NAME",
        0xC000_0123: "SMB2_STATUS_FILE_DELETED",
        0xC000_0124: "SMB2_STATUS_SPECIAL_ACCOUNT",
        0xC000_0125: "SMB2_STATUS_SPECIAL_GROUP",
        0xC000_0126: "SMB2_STATUS_SPECIAL_USER",
        0xC000_0127: "SMB2_STATUS_MEMBERS_PRIMARY_GROUP",
        0xC000_0128: "SMB2_STATUS_FILE_CLOSED",
        0xC000_0129: "SMB2_STATUS_TOO_MANY_THREADS",
        0xC000_012A: "SMB2_STATUS_THREAD_NOT_IN_PROCESS",
        0xC000_012B: "SMB2_STATUS_TOKEN_ALREADY_IN_USE",
        0xC000_012C: "SMB2_STATUS_PAGEFILE_QUOTA_EXCEEDED",
        0xC000_012D: "SMB2_STATUS_COMMITMENT_LIMIT",
        0xC000_012E: "SMB2_STATUS_INVALID_IMAGE_LE_FORMAT",
        0xC000_012F: "SMB2_STATUS_INVALID_IMAGE_NOT_MZ",
        0xC000_0130: "SMB2_STATUS_INVALID_IMAGE_PROTECT",
        0xC000_0131: "SMB2_STATUS_INVALID_IMAGE_WIN_16",
        0xC000_0132: "SMB2_STATUS_LOGON_SERVER_CONFLICT",
        0xC000_0133: "SMB2_STATUS_TIME_DIFFERENCE_AT_DC",
        0xC000_0134: "SMB2_STATUS_SYNCHRONIZATION_REQUIRED",
        0xC000_0135: "SMB2_STATUS_DLL_NOT_FOUND",
        0xC000_0136: "SMB2_STATUS_OPEN_FAILED",
        0xC000_0137: "SMB2_STATUS_IO_PRIVILEGE_FAILED",
        0xC000_0138: "SMB2_STATUS_ORDINAL_NOT_FOUND",
        0xC000_0139: "SMB2_STATUS_ENTRYPOINT_NOT_FOUND",
        0xC000_013A: "SMB2_STATUS_CONTROL_C_EXIT",
        0xC000_013B: "SMB2_STATUS_LOCAL_DISCONNECT",
        0xC000_013C: "SMB2_STATUS_REMOTE_DISCONNECT",
        0xC000_013D: "SMB2_STATUS_REMOTE_RESOURCES",
        0xC000_013E: "SMB2_STATUS_LINK_FAILED",
        0xC000_013F: "SMB2_STATUS_LINK_TIMEOUT",
        0xC000_0140: "SMB2_STATUS_INVALID_CONNECTION",
        0xC000_0141: "SMB2_STATUS_INVALID_ADDRESS",
        0xC000_0142: "SMB2_STATUS_DLL_INIT_FAILED",
        0xC000_0143: "SMB2_STATUS_MISSING_SYSTEMFILE",
        0xC000_0144: "SMB2_STATUS_UNHANDLED_EXCEPTION",
        0xC000_0145: "SMB2_STATUS_APP_INIT_FAILURE",
        0xC000_0146: "SMB2_STATUS_PAGEFILE_CREATE_FAILED",
        0xC000_0147: "SMB2_STATUS_NO_PAGEFILE",
        0xC000_0148: "SMB2_STATUS_INVALID_LEVEL",
        0xC000_0149: "SMB2_STATUS_WRONG_PASSWORD_CORE",
        0xC000_014A: "SMB2_STATUS_ILLEGAL_FLOAT_CONTEXT",
        0xC000_014B: "SMB2_STATUS_PIPE_BROKEN",
        0xC000_014C: "SMB2_STATUS_REGISTRY_CORRUPT",
        0xC000_014D: "SMB2_STATUS_REGISTRY_IO_FAILED",
        0xC000_014E: "SMB2_STATUS_NO_EVENT_PAIR",
        0xC000_014F: "SMB2_STATUS_UNRECOGNIZED_VOLUME",
        0xC000_0150: "SMB2_STATUS_SERIAL_NO_DEVICE_INITED",
        0xC000_0151: "SMB2_STATUS_NO_SUCH_ALIAS",
        0xC000_0152: "SMB2_STATUS_MEMBER_NOT_IN_ALIAS",
        0xC000_0153: "SMB2_STATUS_MEMBER_IN_ALIAS",
        0xC000_0154: "SMB2_STATUS_ALIAS_EXISTS",
        0xC000_0155: "SMB2_STATUS_LOGON_NOT_GRANTED",
        0xC000_0156: "SMB2_STATUS_TOO_MANY_SECRETS",
        0xC000_0157: "SMB2_STATUS_SECRET_TOO_LONG",
        0xC000_0158: "SMB2_STATUS_INTERNAL_DB_ERROR",
        0xC000_0159: "SMB2_STATUS_FULLSCREEN_MODE",
        0xC000_015A: "SMB2_STATUS_TOO_MANY_CONTEXT_IDS",
        0xC000_015B: "SMB2_STATUS_LOGON_TYPE_NOT_GRANTED",
        0xC000_015C: "SMB2_STATUS_NOT_REGISTRY_FILE",
        0xC000_015D: "SMB2_STATUS_NT_CROSS_ENCRYPTION_REQUIRED",
        0xC000_015E: "SMB2_STATUS_DOMAIN_CTRLR_CONFIG_ERROR",
        0xC000_015F: "SMB2_STATUS_FT_MISSING_MEMBER",
        0xC000_0160: "SMB2_STATUS_ILL_FORMED_SERVICE_ENTRY",
        0xC000_0161: "SMB2_STATUS_ILLEGAL_CHARACTER",
        0xC000_0162: "SMB2_STATUS_UNMAPPABLE_CHARACTER",
        0xC000_0163: "SMB2_STATUS_UNDEFINED_CHARACTER",
        0xC000_0164: "SMB2_STATUS_FLOPPY_VOLUME",
        0xC000_0165: "SMB2_STATUS_FLOPPY_ID_MARK_NOT_FOUND",
        0xC000_0166: "SMB2_STATUS_FLOPPY_WRONG_CYLINDER",
        0xC000_0167: "SMB2_STATUS_FLOPPY_UNKNOWN_ERROR",
        0xC000_0168: "SMB2_STATUS_FLOPPY_BAD_REGISTERS",
        0xC000_0169: "SMB2_STATUS_DISK_RECALIBRATE_FAILED",
        0xC000_016A: "SMB2_STATUS_DISK_OPERATION_FAILED",
        0xC000_016B: "SMB2_STATUS_DISK_RESET_FAILED",
        0xC000_016C: "SMB2_STATUS_SHARED_IRQ_BUSY",
        0xC000_016D: "SMB2_STATUS_FT_ORPHANING",
        0xC000_0172: "SMB2_STATUS_PARTITION_FAILURE",
        0xC000_0173: "SMB2_STATUS_INVALID_BLOCK_LENGTH",
        0xC000_0174: "SMB2_STATUS_DEVICE_NOT_PARTITIONED",
        0xC000_0175: "SMB2_STATUS_UNABLE_TO_LOCK_MEDIA",
        0xC000_0176: "SMB2_STATUS_UNABLE_TO_UNLOAD_MEDIA",
        0xC000_0177: "SMB2_STATUS_EOM_OVERFLOW",
        0xC000_0178: "SMB2_STATUS_NO_MEDIA",
        0xC000_017A: "SMB2_STATUS_NO_SUCH_MEMBER",
        0xC000_017B: "SMB2_STATUS_INVALID_MEMBER",
        0xC000_017C: "SMB2_STATUS_KEY_DELETED",
        0xC000_017D: "SMB2_STATUS_NO_LOG_SPACE",
        0xC000_017E: "SMB2_STATUS_TOO_MANY_SIDS",
        0xC000_017F: "SMB2_STATUS_LM_CROSS_ENCRYPTION_REQUIRED",
        0xC000_0180: "SMB2_STATUS_KEY_HAS_CHILDREN",
        0xC000_0181: "SMB2_STATUS_CHILD_MUST_BE_VOLATILE",
        0xC000_0182: "SMB2_STATUS_DEVICE_CONFIGURATION_ERROR",
        0xC000_0183: "SMB2_STATUS_DRIVER_INTERNAL_ERROR",
        0xC000_0184: "SMB2_STATUS_INVALID_DEVICE_STATE",
        0xC000_0185: "SMB2_STATUS_IO_DEVICE_ERROR",
        0xC000_0186: "SMB2_STATUS_DEVICE_PROTOCOL_ERROR",
        0xC000_0187: "SMB2_STATUS_BACKUP_CONTROLLER",
        0xC000_0188: "SMB2_STATUS_LOG_FILE_FULL",
        0xC000_0189: "SMB2_STATUS_TOO_LATE",
        0xC000_018A: "SMB2_STATUS_NO_TRUST_LSA_SECRET",
        0xC000_018B: "SMB2_STATUS_NO_TRUST_SAM_ACCOUNT",
        0xC000_018C: "SMB2_STATUS_TRUSTED_DOMAIN_FAILURE",
        0xC000_018D: "SMB2_STATUS_TRUSTED_RELATIONSHIP_FAILURE",
        0xC000_018E: "SMB2_STATUS_EVENTLOG_FILE_CORRUPT",
        0xC000_018F: "SMB2_STATUS_EVENTLOG_CANT_START",
        0xC000_0190: "SMB2_STATUS_TRUST_FAILURE",
        0xC000_0191: "SMB2_STATUS_MUTANT_LIMIT_EXCEEDED",
        0xC000_0192: "SMB2_STATUS_NETLOGON_NOT_STARTED",
        0xC000_0193: "SMB2_STATUS_ACCOUNT_EXPIRED",
        0xC000_0194: "SMB2_STATUS_POSSIBLE_DEADLOCK",
        0xC000_0195: "SMB2_STATUS_NETWORK_CREDENTIAL_CONFLICT",
        0xC000_0196: "SMB2_STATUS_REMOTE_SESSION_LIMIT",
        0xC000_0197: "SMB2_STATUS_EVENTLOG_FILE_CHANGED",
        0xC000_0198: "SMB2_STATUS_NOLOGON_INTERDOMAIN_TRUST_ACCOUNT",
        0xC000_0199: "SMB2_STATUS_NOLOGON_WORKSTATION_TRUST_ACCOUNT",
        0xC000_019A: "SMB2_STATUS_NOLOGON_SERVER_TRUST_ACCOUNT",
        0xC000_019B: "SMB2_STATUS_DOMAIN_TRUST_INCONSISTENT",
        0xC000_019C: "SMB2_STATUS_FS_DRIVER_REQUIRED",
        0xC000_0202: "SMB2_STATUS_NO_USER_SESSION_KEY",
        0xC000_0203: "SMB2_STATUS_USER_SESSION_DELETED",
        0xC000_0204: "SMB2_STATUS_RESOURCE_LANG_NOT_FOUND",
        0xC000_0205: "SMB2_STATUS_INSUFF_SERVER_RESOURCES",
        0xC000_0206: "SMB2_STATUS_INVALID_BUFFER_SIZE",
        0xC000_0207: "SMB2_STATUS_INVALID_ADDRESS_COMPONENT",
        0xC000_0208: "SMB2_STATUS_INVALID_ADDRESS_WILDCARD",
        0xC000_0209: "SMB2_STATUS_TOO_MANY_ADDRESSES",
        0xC000_020A: "SMB2_STATUS_ADDRESS_ALREADY_EXISTS",
        0xC000_020B: "SMB2_STATUS_ADDRESS_CLOSED",
        0xC000_020C: "SMB2_STATUS_CONNECTION_DISCONNECTED",
        0xC000_020D: "SMB2_STATUS_CONNECTION_RESET",
        0xC000_020E: "SMB2_STATUS_TOO_MANY_NODES",
        0xC000_020F: "SMB2_STATUS_TRANSACTION_ABORTED",
        0xC000_0210: "SMB2_STATUS_TRANSACTION_TIMED_OUT",
        0xC000_0211: "SMB2_STATUS_TRANSACTION_NO_RELEASE",
        0xC000_0212: "SMB2_STATUS_TRANSACTION_NO_MATCH",
        0xC000_0213: "SMB2_STATUS_TRANSACTION_RESPONDED",
        0xC000_0214: "SMB2_STATUS_TRANSACTION_INVALID_ID",
        0xC000_0215: "SMB2_STATUS_TRANSACTION_INVALID_TYPE",
        0xC000_0216: "SMB2_STATUS_NOT_SERVER_SESSION",
        0xC000_0217: "SMB2_STATUS_NOT_CLIENT_SESSION",
        0xC000_0218: "SMB2_STATUS_CANNOT_LOAD_REGISTRY_FILE",
        0xC000_0219: "SMB2_STATUS_DEBUG_ATTACH_FAILED",
        0xC000_021A: "SMB2_STATUS_SYSTEM_PROCESS_TERMINATED",
        0xC000_021B: "SMB2_STATUS_DATA_NOT_ACCEPTED",
        0xC000_021C: "SMB2_STATUS_NO_BROWSER_SERVERS_FOUND",
        0xC000_021D: "SMB2_STATUS_VDM_HARD_ERROR",
        0xC000_021E: "SMB2_STATUS_DRIVER_CANCEL_TIMEOUT",
        0xC000_021F: "SMB2_STATUS_REPLY_MESSAGE_MISMATCH",
        0xC000_0220: "SMB2_STATUS_MAPPED_ALIGNMENT",
        0xC000_0221: "SMB2_STATUS_IMAGE_CHECKSUM_MISMATCH",
        0xC000_0222: "SMB2_STATUS_LOST_WRITEBEHIND_DATA",
        0xC000_0223: "SMB2_STATUS_CLIENT_SERVER_PARAMETERS_INVALID",
        0xC000_0224: "SMB2_STATUS_PASSWORD_MUST_CHANGE",
        0xC000_0225: "SMB2_STATUS_NOT_FOUND",
        0xC000_0226: "SMB2_STATUS_NOT_TINY_STREAM",
        0xC000_0227: "SMB2_STATUS_RECOVERY_FAILURE",
        0xC000_0228: "SMB2_STATUS_STACK_OVERFLOW_READ",
        0xC000_0229: "SMB2_STATUS_FAIL_CHECK",
        0xC000_022A: "SMB2_STATUS_DUPLICATE_OBJECTID",
        0xC000_022B: "SMB2_STATUS_OBJECTID_EXISTS",
        0xC000_022C: "SMB2_STATUS_CONVERT_TO_LARGE",
        0xC000_022D: "SMB2_STATUS_RETRY",
        0xC000_022E: "SMB2_STATUS_FOUND_OUT_OF_SCOPE",
        0xC000_022F: "SMB2_STATUS_ALLOCATE_BUCKET",
        0xC000_0230: "SMB2_STATUS_PROPSET_NOT_FOUND",
        0xC000_0231: "SMB2_STATUS_MARSHALL_OVERFLOW",
        0xC000_0232: "SMB2_STATUS_INVALID_VARIANT",
        0xC000_0233: "SMB2_STATUS_DOMAIN_CONTROLLER_NOT_FOUND",
        0xC000_0234: "SMB2_STATUS_ACCOUNT_LOCKED_OUT",
        0xC000_0235: "SMB2_STATUS_HANDLE_NOT_CLOSABLE",
        0xC000_0236: "SMB2_STATUS_CONNECTION_REFUSED",
        0xC000_0237: "SMB2_STATUS_GRACEFUL_DISCONNECT",
        0xC000_0238: "SMB2_STATUS_ADDRESS_ALREADY_ASSOCIATED",
        0xC000_0239: "SMB2_STATUS_ADDRESS_NOT_ASSOCIATED",
        0xC000_023A: "SMB2_STATUS_CONNECTION_INVALID",
        0xC000_023B: "SMB2_STATUS_CONNECTION_ACTIVE",
        0xC000_023C: "SMB2_STATUS_NETWORK_UNREACHABLE",
        0xC000_023D: "SMB2_STATUS_HOST_UNREACHABLE",
        0xC000_023E: "SMB2_STATUS_PROTOCOL_UNREACHABLE",
        0xC000_023F: "SMB2_STATUS_PORT_UNREACHABLE",
        0xC000_0240: "SMB2_STATUS_REQUEST_ABORTED",
        0xC000_0241: "SMB2_STATUS_CONNECTION_ABORTED",
        0xC000_0242: "SMB2_STATUS_BAD_COMPRESSION_BUFFER",
        0xC000_0243: "SMB2_STATUS_USER_MAPPED_FILE",
        0xC000_0244: "SMB2_STATUS_AUDIT_FAILED",
        0xC000_0245: "SMB2_STATUS_TIMER_RESOLUTION_NOT_SET",
        0xC000_0246: "SMB2_STATUS_CONNECTION_COUNT_LIMIT",
        0xC000_0247: "SMB2_STATUS_LOGIN_TIME_RESTRICTION",
        0xC000_0248: "SMB2_STATUS_LOGIN_WKSTA_RESTRICTION",
        0xC000_0249: "SMB2_STATUS_IMAGE_MP_UP_MISMATCH",
        0xC000_0250: "SMB2_STATUS_INSUFFICIENT_LOGON_INFO",
        0xC000_0251: "SMB2_STATUS_BAD_DLL_ENTRYPOINT",
        0xC000_0252: "SMB2_STATUS_BAD_SERVICE_ENTRYPOINT",
        0xC000_0253: "SMB2_STATUS_LPC_REPLY_LOST",
        0xC000_0254: "SMB2_STATUS_IP_ADDRESS_CONFLICT1",
        0xC000_0255: "SMB2_STATUS_IP_ADDRESS_CONFLICT2",
        0xC000_0256: "SMB2_STATUS_REGISTRY_QUOTA_LIMIT",
        0xC000_0257: "SMB2_STATUS_PATH_NOT_COVERED",
        0xC000_0258: "SMB2_STATUS_NO_CALLBACK_ACTIVE",
        0xC000_0259: "SMB2_STATUS_LICENSE_QUOTA_EXCEEDED",
        0xC000_025A: "SMB2_STATUS_PWD_TOO_SHORT",
        0xC000_025B: "SMB2_STATUS_PWD_TOO_RECENT",
        0xC000_025C: "SMB2_STATUS_PWD_HISTORY_CONFLICT",
        0xC000_025E: "SMB2_STATUS_PLUGPLAY_NO_DEVICE",
        0xC000_025F: "SMB2_STATUS_UNSUPPORTED_COMPRESSION",
        0xC000_0260: "SMB2_STATUS_INVALID_HW_PROFILE",
        0xC000_0261: "SMB2_STATUS_INVALID_PLUGPLAY_DEVICE_PATH",
        0xC000_0262: "SMB2_STATUS_DRIVER_ORDINAL_NOT_FOUND",
        0xC000_0263: "SMB2_STATUS_DRIVER_ENTRYPOINT_NOT_FOUND",
        0xC000_0264: "SMB2_STATUS_RESOURCE_NOT_OWNED",
        0xC000_0265: "SMB2_STATUS_TOO_MANY_LINKS",
        0xC000_0266: "SMB2_STATUS_QUOTA_LIST_INCONSISTENT",
        0xC000_0267: "SMB2_STATUS_FILE_IS_OFFLINE",
        0xC000_026E: "SMB2_STATUS_VOLUME_DISMOUNTED",
        0xC000_0275: "SMB2_STATUS_NOT_A_REPARSE_POINT",
        0xC000_0276: "SMB2_STATUS_IO_REPARSE_TAG_INVALID",
        0xC000_0277: "SMB2_STATUS_IO_REPARSE_TAG_MISMATCH",
        0xC000_0278: "SMB2_STATUS_IO_REPARSE_DATA_INVALID",
        0xC000_0279: "SMB2_STATUS_IO_REPARSE_TAG_NOT_HANDLED",
        0xC000_0280: "SMB2_STATUS_REPARSE_POINT_NOT_RESOLVED",
        0xC000_0281: "SMB2_STATUS_DIRECTORY_IS_A_REPARSE_POINT",
        0xC000_0466: "SMB2_STATUS_SERVER_UNAVAILABLE",
        0x8000_0005: "SMB2_STATUS_BUFFER_OVERFLOW",
        0x8000_002D: "SMB2_STATUS_STOPPED_ON_SYMLINK",
        0x0000_010C: "SMB2_STATUS_NOTIFY_ENUM_DIR",
    ]

    /// Whether this status code has a known symbolic name.
    public var isKnown: Bool {
        Self.knownNames[rawValue] != nil
    }

    /// The symbolic SMB2/NTSTATUS name, or an unknown placeholder carrying the raw hex value.
    public var name: String {
        Self.knownNames[rawValue] ?? "SMB2_STATUS_UNKNOWN_\(hex(rawValue))"
    }

    /// A human-readable version of ``name``.
    public var friendlyName: String {
        let lc = name
            .replacingOccurrences(of: "SMB2_STATUS_", with: "")
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
        return lc.prefix(1).uppercased() + lc.dropFirst()
    }

    /// The severity encoded in the top two bits of ``rawValue``.
    public var severity: Severity {
        .init(rawValue: rawValue & Severity.mask)!
    }

    public var description: String {
        "\(name) (\(hex(rawValue)), severity: \(severity))"
    }
}
