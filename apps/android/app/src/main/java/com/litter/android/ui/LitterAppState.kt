package com.litter.android.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import com.litter.android.core.bridge.CodexRuntimeStartupPolicy
import com.litter.android.core.network.DiscoveredServer
import com.litter.android.core.network.DiscoverySource
import com.litter.android.core.network.ServerDiscoveryService
import com.litter.android.state.AccountState
import com.litter.android.state.ApprovalDecision
import com.litter.android.state.AppState
import com.litter.android.state.AuthStatus
import com.litter.android.state.ChatMessage
import com.litter.android.state.ExperimentalFeature
import com.litter.android.state.FuzzyFileSearchResult
import com.litter.android.state.ModelOption
import com.litter.android.state.ModelSelection
import com.litter.android.state.PendingApproval
import com.litter.android.state.ServerConfig
import com.litter.android.state.ServerConnectionStatus
import com.litter.android.state.ServerManager
import com.litter.android.state.ServerSource
import com.litter.android.state.SkillMentionInput
import com.litter.android.state.SkillMetadata
import com.litter.android.state.ThreadKey
import com.litter.android.state.ThreadState
import com.litter.android.state.ThreadStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.io.Closeable
import java.util.concurrent.atomic.AtomicInteger

private const val UI_PREFERENCES_NAME = "litter_ui_prefs"
private const val CONVERSATION_TEXT_SIZE_STEP_KEY = "conversation_text_size_step"

data class DirectoryPickerUiState(
    val isVisible: Boolean = false,
    val selectedServerId: String? = null,
    val currentPath: String = "",
    val entries: List<String> = emptyList(),
    val recentDirectories: List<RecentDirectoryUiState> = emptyList(),
    val isLoading: Boolean = false,
    val errorMessage: String? = null,
    val searchQuery: String = "",
    val showHiddenDirectories: Boolean = false,
)

data class RecentDirectoryUiState(
    val path: String,
    val lastUsedAtEpochMillis: Long,
    val useCount: Int,
)

data class UiDiscoveredServer(
    val id: String,
    val name: String,
    val host: String,
    val port: Int,
    val source: DiscoverySource,
    val hasCodexServer: Boolean,
)

data class DiscoveryUiState(
    val isVisible: Boolean = false,
    val isLoading: Boolean = false,
    val servers: List<UiDiscoveredServer> = emptyList(),
    val manualHost: String = "",
    val manualPort: String = "4222",
    val connectingServerId: String? = null,
    val errorMessage: String? = null,
)

data class UiShellState(
    val isSidebarOpen: Boolean = false,
    val connectionStatus: ServerConnectionStatus = ServerConnectionStatus.DISCONNECTED,
    val connectionError: String? = null,
    val connectedServers: List<ServerConfig> = emptyList(),
    val activeServerId: String? = null,
    val serverCount: Int = 0,
    val models: List<ModelOption> = emptyList(),
    val selectedModelId: String? = null,
    val selectedReasoningEffort: String? = "medium",
    val approvalPolicy: String = "never",
    val sandboxMode: String = "workspace-write",
    val sessions: List<ThreadState> = emptyList(),
    val sessionSearchQuery: String = "",
    val sessionServerFilterId: String? = null,
    val sessionShowOnlyForks: Boolean = false,
    val sessionWorkspaceSortModeRaw: String = "MOST_RECENT",
    val collapsedSessionFolders: Set<String> = emptySet(),
    val activeThreadKey: ThreadKey? = null,
    val messages: List<ChatMessage> = emptyList(),
    val toolTargetLabelsById: Map<String, String> = emptyMap(),
    val conversationTextSizeStep: Int = ConversationTextSizing.DEFAULT_STEP,
    val draft: String = "",
    val isSending: Boolean = false,
    val currentCwd: String = "/",
    val directoryPicker: DirectoryPickerUiState = DirectoryPickerUiState(),
    val discovery: DiscoveryUiState = DiscoveryUiState(),
    val showSettings: Boolean = false,
    val showAccount: Boolean = false,
    val accountOpenedFromSettings: Boolean = false,
    val accountState: AccountState = AccountState(),
    val activePendingApproval: PendingApproval? = null,
    val apiKeyDraft: String = "",
    val isAuthWorking: Boolean = false,
    val uiError: String? = null,
)

interface LitterAppState : Closeable {
    val uiState: StateFlow<UiShellState>

    fun toggleSidebar()

    fun dismissSidebar()

    fun openSidebar()

    fun selectModel(modelId: String)

    fun selectReasoningEffort(effort: String)

    fun selectSession(threadKey: ThreadKey)

    fun updateSessionSearchQuery(value: String)

    fun updateSessionServerFilter(serverId: String?)

    fun updateSessionShowOnlyForks(value: Boolean)

    fun updateSessionWorkspaceSortMode(rawValue: String)

    fun clearSessionFilters()

    fun toggleSessionFolder(folderPath: String)

    fun updateDraft(value: String)

    fun updateConversationTextSizeStep(step: Int)

    fun refreshSessions()

    fun openNewSessionPicker()

    fun dismissDirectoryPicker()

    fun updateDirectoryPickerServer(serverId: String)

    fun updateDirectorySearchQuery(value: String)

    fun updateShowHiddenDirectories(value: Boolean)

    fun navigateDirectoryInto(entry: String)

    fun navigateDirectoryUp()

    fun navigateDirectoryToPath(path: String)

    fun reloadDirectoryPicker()

    fun confirmStartSessionFromPicker()

    fun startSessionFromRecent(path: String)

    fun removeRecentDirectory(path: String)

    fun clearRecentDirectories()

    fun sendDraft(skillMentions: List<SkillMentionInput> = emptyList())

    fun interrupt()

    fun updateComposerPermissions(
        approvalPolicy: String,
        sandboxMode: String,
    )

    fun respondToPendingApproval(
        approvalId: String,
        decision: ApprovalDecision,
    )

    fun startReview(
        onComplete: (Result<Unit>) -> Unit,
    )

    fun renameActiveThread(
        name: String,
        onComplete: (Result<Unit>) -> Unit,
    )

    fun renameSession(
        threadKey: ThreadKey,
        name: String,
        onComplete: (Result<Unit>) -> Unit,
    )

    fun editMessage(
        message: ChatMessage,
    )

    fun forkConversation()

    fun forkSession(
        threadKey: ThreadKey,
    )

    fun forkConversationFromMessage(
        message: ChatMessage,
    )

    fun archiveSession(
        threadKey: ThreadKey,
    )

    fun listExperimentalFeatures(
        onComplete: (Result<List<ExperimentalFeature>>) -> Unit,
    )

    fun setExperimentalFeatureEnabled(
        featureName: String,
        enabled: Boolean,
        onComplete: (Result<Unit>) -> Unit,
    )

    fun listSkills(
        cwd: String?,
        forceReload: Boolean,
        onComplete: (Result<List<SkillMetadata>>) -> Unit,
    )

    fun openSettings()

    fun dismissSettings()

    fun openAccount()

    fun dismissAccount()

    fun updateApiKeyDraft(value: String)

    fun loginWithChatGpt()

    fun loginWithApiKey()

    fun logoutAccount()

    fun cancelLogin()

    fun copyBundledLogs()

    fun openDiscovery()

    fun dismissDiscovery()

    fun refreshDiscovery()

    fun connectDiscoveredServer(id: String)

    fun updateManualHost(value: String)

    fun updateManualPort(value: String)

    fun connectManualServer()

    fun searchComposerFiles(
        query: String,
        onComplete: (Result<List<FuzzyFileSearchResult>>) -> Unit,
    )

    fun removeServer(serverId: String)

    fun clearUiError()
}

class DefaultLitterAppState(
    private val appContext: Context,
    private val serverManager: ServerManager,
    private val discoveryService: ServerDiscoveryService = ServerDiscoveryService(),
    private val recentDirectoryStore: RecentDirectoryStore? = null,
) : LitterAppState {
    private val uiPreferences by lazy {
        appContext.getSharedPreferences(UI_PREFERENCES_NAME, Context.MODE_PRIVATE)
    }
    private val _uiState =
        MutableStateFlow(
            UiShellState(
                conversationTextSizeStep =
                    ConversationTextSizing.clampStep(
                        uiPreferences.getInt(
                            CONVERSATION_TEXT_SIZE_STEP_KEY,
                            ConversationTextSizing.DEFAULT_STEP,
                        ),
                    ),
            ),
        )
    override val uiState: StateFlow<UiShellState> = _uiState.asStateFlow()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val directoryPickerRequestVersion = AtomicInteger(0)
    private val discoveryScanVersion = AtomicInteger(0)

    private val observerHandle: Closeable =
        serverManager.observe { backend ->
            mergeBackendState(backend)
        }

    init {
        serverManager.updateComposerPermissions(
            approvalPolicy = _uiState.value.approvalPolicy,
            sandboxMode = _uiState.value.sandboxMode,
        )
        connectAndPrime()
        scope.launch { runForegroundRefreshLoop() }
    }

    override fun close() {
        observerHandle.close()
        scope.cancel()
        serverManager.close()
    }

    override fun toggleSidebar() {
        _uiState.update { current ->
            val isClosing = current.isSidebarOpen
            current.copy(
                isSidebarOpen = !current.isSidebarOpen,
                sessionSearchQuery = if (isClosing) "" else current.sessionSearchQuery,
            )
        }
    }

    override fun dismissSidebar() {
        _uiState.update { it.copy(isSidebarOpen = false, sessionSearchQuery = "") }
    }

    override fun openSidebar() {
        _uiState.update { it.copy(isSidebarOpen = true) }
    }

    override fun selectModel(modelId: String) {
        serverManager.updateModelSelection(modelId = modelId)
    }

    override fun selectReasoningEffort(effort: String) {
        serverManager.updateModelSelection(reasoningEffort = effort)
    }

    override fun selectSession(threadKey: ThreadKey) {
        val session = _uiState.value.sessions.firstOrNull { it.key == threadKey } ?: return
        serverManager.selectThread(threadKey = threadKey, cwdForLazyResume = session.cwd) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to resume session")
            }
            result.onSuccess {
                _uiState.update { it.copy(isSidebarOpen = false, sessionSearchQuery = "") }
            }
        }
    }

    override fun updateSessionSearchQuery(value: String) {
        _uiState.update { it.copy(sessionSearchQuery = value) }
    }

    override fun updateSessionServerFilter(serverId: String?) {
        _uiState.update { current ->
            if (current.sessionServerFilterId == serverId) {
                current
            } else {
                current.copy(sessionServerFilterId = serverId)
            }
        }
    }

    override fun updateSessionShowOnlyForks(value: Boolean) {
        _uiState.update { current ->
            if (current.sessionShowOnlyForks == value) {
                current
            } else {
                current.copy(sessionShowOnlyForks = value)
            }
        }
    }

    override fun updateSessionWorkspaceSortMode(rawValue: String) {
        _uiState.update { current ->
            if (current.sessionWorkspaceSortModeRaw == rawValue) {
                current
            } else {
                current.copy(sessionWorkspaceSortModeRaw = rawValue)
            }
        }
    }

    override fun clearSessionFilters() {
        _uiState.update { current ->
            if (current.sessionServerFilterId == null && !current.sessionShowOnlyForks) {
                current
            } else {
                current.copy(
                    sessionServerFilterId = null,
                    sessionShowOnlyForks = false,
                )
            }
        }
    }

    override fun toggleSessionFolder(folderPath: String) {
        val normalizedFolderPath = folderPath.trim()
        if (normalizedFolderPath.isEmpty()) {
            return
        }
        _uiState.update { current ->
            val nextCollapsedFolders =
                if (current.collapsedSessionFolders.contains(normalizedFolderPath)) {
                    current.collapsedSessionFolders - normalizedFolderPath
                } else {
                    current.collapsedSessionFolders + normalizedFolderPath
                }
            current.copy(collapsedSessionFolders = nextCollapsedFolders)
        }
    }

    override fun updateDraft(value: String) {
        _uiState.update { it.copy(draft = value) }
    }

    override fun updateConversationTextSizeStep(step: Int) {
        val clamped = ConversationTextSizing.clampStep(step)
        _uiState.update { current ->
            if (current.conversationTextSizeStep == clamped) {
                current
            } else {
                current.copy(conversationTextSizeStep = clamped)
            }
        }
        uiPreferences
            .edit()
            .putInt(CONVERSATION_TEXT_SIZE_STEP_KEY, clamped)
            .apply()
    }

    override fun refreshSessions() {
        serverManager.refreshSessions { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to refresh sessions")
            }
        }
    }

    override fun openNewSessionPicker() {
        val snapshot = _uiState.value
        val selectedServerId =
            resolveDirectoryPickerDefaultServerId(
                connectedServers = snapshot.connectedServers,
                activeServerId = snapshot.activeServerId,
            )

        if (selectedServerId == null) {
            openDiscovery()
            return
        }

        _uiState.update {
            it.copy(
                directoryPicker =
                    it.directoryPicker.copy(
                        isVisible = true,
                        selectedServerId = selectedServerId,
                        currentPath = "",
                        entries = emptyList(),
                        recentDirectories = loadRecentDirectoriesForServer(selectedServerId),
                        isLoading = true,
                        errorMessage = null,
                        searchQuery = "",
                        showHiddenDirectories = false,
                    ),
            )
        }
        reloadDirectoryPickerFromHome(selectedServerId)
    }

    override fun dismissDirectoryPicker() {
        directoryPickerRequestVersion.incrementAndGet()
        _uiState.update {
            it.copy(
                directoryPicker =
                    it.directoryPicker.copy(
                        isVisible = false,
                        selectedServerId = null,
                        errorMessage = null,
                        recentDirectories = emptyList(),
                        isLoading = false,
                        searchQuery = "",
                        showHiddenDirectories = false,
                    ),
            )
        }
    }

    override fun updateDirectoryPickerServer(serverId: String) {
        val picker = _uiState.value.directoryPicker
        if (!picker.isVisible || picker.selectedServerId == serverId) {
            return
        }
        _uiState.update {
            it.copy(
                directoryPicker =
                    it.directoryPicker.copy(
                        selectedServerId = serverId,
                        currentPath = "",
                        entries = emptyList(),
                        recentDirectories = loadRecentDirectoriesForServer(serverId),
                        isLoading = true,
                        errorMessage = null,
                        searchQuery = "",
                    ),
            )
        }
        reloadDirectoryPickerFromHome(serverId)
    }

    override fun updateDirectorySearchQuery(value: String) {
        _uiState.update {
            it.copy(
                directoryPicker = it.directoryPicker.copy(searchQuery = value),
            )
        }
    }

    override fun updateShowHiddenDirectories(value: Boolean) {
        _uiState.update {
            it.copy(
                directoryPicker = it.directoryPicker.copy(showHiddenDirectories = value),
            )
        }
    }

    override fun navigateDirectoryInto(entry: String) {
        val picker = _uiState.value.directoryPicker
        val serverId = picker.selectedServerId
        if (serverId.isNullOrBlank()) {
            setUiError("No server selected for directory picker")
            return
        }
        val current = picker.currentPath.ifBlank { "/" }
        val target =
            if (current == "/") {
                "/$entry"
            } else {
                "$current/$entry"
            }
        loadDirectory(path = target, serverId = serverId)
    }

    override fun navigateDirectoryUp() {
        val picker = _uiState.value.directoryPicker
        val serverId = picker.selectedServerId
        if (serverId.isNullOrBlank()) {
            setUiError("No server selected for directory picker")
            return
        }
        val current = picker.currentPath.ifBlank { "/" }
        if (current == "/") {
            loadDirectory(path = "/", serverId = serverId)
            return
        }
        val trimmed = current.trimEnd('/')
        val up = trimmed.substringBeforeLast('/', "/").ifBlank { "/" }
        loadDirectory(path = up, serverId = serverId)
    }

    override fun navigateDirectoryToPath(path: String) {
        val picker = _uiState.value.directoryPicker
        val serverId = picker.selectedServerId
        if (serverId.isNullOrBlank()) {
            setUiError("No server selected for directory picker")
            return
        }
        val normalizedPath = path.trim().ifEmpty { "/" }
        loadDirectory(path = normalizedPath, serverId = serverId)
    }

    override fun reloadDirectoryPicker() {
        val picker = _uiState.value.directoryPicker
        val serverId = picker.selectedServerId
        if (serverId.isNullOrBlank()) {
            return
        }
        val targetPath = picker.currentPath.ifBlank { "/" }
        loadDirectory(path = targetPath, serverId = serverId)
    }

    override fun confirmStartSessionFromPicker() {
        val snapshot = _uiState.value
        val serverId = snapshot.directoryPicker.selectedServerId
        if (serverId.isNullOrBlank()) {
            setUiError("No server selected for new session")
            return
        }
        val pickerPath = snapshot.directoryPicker.currentPath
        if (pickerPath.isBlank()) {
            setUiError("Directory listing is still loading")
            return
        }
        startSessionFromDirectory(
            serverId = serverId,
            cwd = pickerPath,
            snapshot = snapshot,
        )
    }

    override fun startSessionFromRecent(path: String) {
        val snapshot = _uiState.value
        val serverId = snapshot.directoryPicker.selectedServerId
        if (serverId.isNullOrBlank()) {
            setUiError("No server selected for new session")
            return
        }
        val cwd = path.trim()
        if (cwd.isEmpty()) {
            return
        }
        startSessionFromDirectory(
            serverId = serverId,
            cwd = cwd,
            snapshot = snapshot,
        )
    }

    override fun removeRecentDirectory(path: String) {
        val serverId = _uiState.value.directoryPicker.selectedServerId
        if (serverId.isNullOrBlank()) {
            return
        }
        val updatedRecents =
            recentDirectoryStore
                ?.remove(serverId = serverId, path = path)
                ?.map { it.toUiState() }
                .orEmpty()
        _uiState.update { current ->
            current.copy(
                directoryPicker = current.directoryPicker.copy(recentDirectories = updatedRecents),
            )
        }
    }

    override fun clearRecentDirectories() {
        val serverId = _uiState.value.directoryPicker.selectedServerId
        if (serverId.isNullOrBlank()) {
            return
        }
        recentDirectoryStore?.clear(serverId)
        _uiState.update { current ->
            current.copy(
                directoryPicker = current.directoryPicker.copy(recentDirectories = emptyList()),
            )
        }
    }

    private fun startSessionFromDirectory(
        serverId: String,
        cwd: String,
        snapshot: UiShellState,
    ) {
        val modelSelection =
            ModelSelection(
                modelId = snapshot.selectedModelId,
                reasoningEffort = snapshot.selectedReasoningEffort,
            )
        serverManager.startThread(
            cwd = cwd,
            modelSelection = modelSelection,
            serverId = serverId,
        ) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to start session")
            }
            result.onSuccess {
                val updatedRecents =
                    recentDirectoryStore
                        ?.record(serverId = serverId, path = cwd)
                        ?.map { it.toUiState() }
                        .orEmpty()
                directoryPickerRequestVersion.incrementAndGet()
                _uiState.update {
                    it.copy(
                        isSidebarOpen = false,
                        sessionSearchQuery = "",
                        directoryPicker =
                            it.directoryPicker.copy(
                                isVisible = false,
                                selectedServerId = null,
                                errorMessage = null,
                                recentDirectories = updatedRecents,
                                searchQuery = "",
                                showHiddenDirectories = false,
                            ),
                    )
                }
                refreshSessions()
            }
        }
    }

    override fun sendDraft(skillMentions: List<SkillMentionInput>) {
        val snapshot = _uiState.value
        val prompt = snapshot.draft.trim()
        if (prompt.isEmpty() || snapshot.isSending) {
            return
        }

        _uiState.update { it.copy(draft = "") }

        val modelSelection =
            ModelSelection(
                modelId = snapshot.selectedModelId,
                reasoningEffort = snapshot.selectedReasoningEffort,
            )

        serverManager.sendMessage(
            text = prompt,
            cwd = snapshot.currentCwd,
            modelSelection = modelSelection,
            skillMentions = skillMentions,
        ) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to send message")
            }
        }
    }

    override fun interrupt() {
        serverManager.interrupt { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to interrupt turn")
            }
        }
    }

    override fun updateComposerPermissions(
        approvalPolicy: String,
        sandboxMode: String,
    ) {
        val normalizedApproval = approvalPolicy.trim().ifEmpty { "never" }
        val normalizedSandbox = sandboxMode.trim().ifEmpty { "workspace-write" }
        _uiState.update {
            it.copy(
                approvalPolicy = normalizedApproval,
                sandboxMode = normalizedSandbox,
            )
        }
        serverManager.updateComposerPermissions(
            approvalPolicy = normalizedApproval,
            sandboxMode = normalizedSandbox,
        )
    }

    override fun respondToPendingApproval(
        approvalId: String,
        decision: ApprovalDecision,
    ) {
        serverManager.respondToPendingApproval(approvalId = approvalId, decision = decision)
    }

    override fun startReview(onComplete: (Result<Unit>) -> Unit) {
        serverManager.startReviewOnActiveThread { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to start review")
            }
            onComplete(result)
        }
    }

    override fun renameActiveThread(
        name: String,
        onComplete: (Result<Unit>) -> Unit,
    ) {
        serverManager.renameActiveThread(name) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to rename thread")
            }
            onComplete(result)
        }
    }

    override fun renameSession(
        threadKey: ThreadKey,
        name: String,
        onComplete: (Result<Unit>) -> Unit,
    ) {
        serverManager.renameThread(threadKey, name) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to rename thread")
            }
            onComplete(result)
        }
    }

    override fun editMessage(message: ChatMessage) {
        serverManager.editMessage(message.id) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to edit message")
            }
            result.onSuccess {
                _uiState.update { it.copy(draft = message.text) }
            }
        }
    }

    override fun forkConversation() {
        serverManager.forkConversation { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to fork conversation")
            }
            result.onSuccess {
                _uiState.update { it.copy(isSidebarOpen = false, sessionSearchQuery = "") }
            }
        }
    }

    override fun forkSession(threadKey: ThreadKey) {
        serverManager.forkThread(threadKey) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to fork conversation")
            }
            result.onSuccess {
                _uiState.update { it.copy(isSidebarOpen = false, sessionSearchQuery = "") }
            }
        }
    }

    override fun forkConversationFromMessage(message: ChatMessage) {
        serverManager.forkConversationFromMessage(message.id) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to fork conversation")
            }
        }
    }

    override fun archiveSession(threadKey: ThreadKey) {
        serverManager.archiveThread(threadKey) { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to delete session")
            }
        }
    }

    override fun listExperimentalFeatures(onComplete: (Result<List<ExperimentalFeature>>) -> Unit) {
        serverManager.listExperimentalFeatures(onComplete = onComplete)
    }

    override fun setExperimentalFeatureEnabled(
        featureName: String,
        enabled: Boolean,
        onComplete: (Result<Unit>) -> Unit,
    ) {
        serverManager.setExperimentalFeatureEnabled(
            featureName = featureName,
            enabled = enabled,
            onComplete = onComplete,
        )
    }

    override fun listSkills(
        cwd: String?,
        forceReload: Boolean,
        onComplete: (Result<List<SkillMetadata>>) -> Unit,
    ) {
        val normalizedCwd = cwd?.trim()?.takeIf { it.isNotEmpty() }
        serverManager.listSkills(
            cwds = normalizedCwd?.let { listOf(it) },
            forceReload = forceReload,
            onComplete = onComplete,
        )
    }

    override fun openSettings() {
        _uiState.update {
            it.copy(
                showSettings = true,
                showAccount = false,
                accountOpenedFromSettings = false,
                discovery = it.discovery.copy(isVisible = false),
            )
        }
    }

    override fun dismissSettings() {
        _uiState.update { it.copy(showSettings = false, accountOpenedFromSettings = false) }
    }

    override fun openAccount() {
        _uiState.update { it.copy(showSettings = false, showAccount = true, accountOpenedFromSettings = true) }
        serverManager.refreshAccountState { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to refresh account")
            }
        }
    }

    override fun dismissAccount() {
        _uiState.update { current ->
            current.copy(
                showAccount = false,
                showSettings = current.accountOpenedFromSettings,
                accountOpenedFromSettings = false,
            )
        }
    }

    override fun updateApiKeyDraft(value: String) {
        _uiState.update { it.copy(apiKeyDraft = value) }
    }

    override fun loginWithChatGpt() {
        _uiState.update { it.copy(isAuthWorking = true) }
        serverManager.loginWithChatGpt { result ->
            _uiState.update { it.copy(isAuthWorking = false) }
            result.onFailure { error ->
                setUiError(error.message ?: "ChatGPT login start failed")
            }
        }
    }

    override fun loginWithApiKey() {
        val key = _uiState.value.apiKeyDraft.trim()
        if (key.isEmpty()) {
            return
        }
        _uiState.update { it.copy(isAuthWorking = true) }
        serverManager.loginWithApiKey(key) { result ->
            _uiState.update { it.copy(isAuthWorking = false) }
            result.onFailure { error ->
                setUiError(error.message ?: "API key login failed")
            }
            result.onSuccess {
                _uiState.update { it.copy(apiKeyDraft = "") }
            }
        }
    }

    override fun logoutAccount() {
        _uiState.update { it.copy(isAuthWorking = true) }
        serverManager.logoutAccount { result ->
            _uiState.update { it.copy(isAuthWorking = false) }
            result.onFailure { error ->
                setUiError(error.message ?: "Logout failed")
            }
        }
    }

    override fun cancelLogin() {
        serverManager.cancelLogin { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Cancel login failed")
            }
        }
    }

    override fun copyBundledLogs() {
        serverManager.readBundledLogs { result ->
            result.onFailure { error ->
                setUiError(error.message ?: "Failed to read bundled logs")
            }
            result.onSuccess { logs ->
                val clipboard = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                clipboard.setPrimaryClip(ClipData.newPlainText("Bundled Codex Logs", logs))
                setUiError("Bundled logs copied to clipboard. Paste them here and I can debug quickly.")
            }
        }
    }

    override fun openDiscovery() {
        _uiState.update {
            it.copy(
                discovery = it.discovery.copy(isVisible = true),
                isSidebarOpen = false,
                sessionSearchQuery = "",
                showSettings = false,
                showAccount = false,
                accountOpenedFromSettings = false,
            )
        }
        refreshDiscovery()
    }

    override fun dismissDiscovery() {
        discoveryScanVersion.incrementAndGet()
        _uiState.update {
            it.copy(
                discovery = it.discovery.copy(isVisible = false, errorMessage = null, connectingServerId = null),
            )
        }
    }

    override fun refreshDiscovery() {
        val currentVersion = discoveryScanVersion.incrementAndGet()
        _uiState.update {
            it.copy(
                discovery =
                    it.discovery.copy(
                        isVisible = true,
                        isLoading = true,
                        connectingServerId = null,
                        errorMessage = null,
                        servers = emptyList(),
                    ),
            )
        }

        scope.launch {
            val hideOnDeviceServer = !CodexRuntimeStartupPolicy.onDeviceBridgeEnabled()

            fun mapServers(servers: List<DiscoveredServer>): List<UiDiscoveredServer> =
                servers
                    .map { discovered -> discovered.toUi() }
                    .filterNot { server ->
                        hideOnDeviceServer &&
                            (server.source == DiscoverySource.LOCAL || server.id == "local")
                    }

            val result =
                runCatching {
                    discoveryService.discoverProgressive { servers ->
                        _uiState.update { state ->
                            if (!state.discovery.isVisible || currentVersion != discoveryScanVersion.get()) {
                                return@update state
                            }
                            state.copy(
                                discovery =
                                    state.discovery.copy(
                                        isLoading = true,
                                        errorMessage = null,
                                        servers = mapServers(servers),
                                    ),
                            )
                        }
                    }
                }

            result.onFailure { error ->
                _uiState.update {
                    if (!it.discovery.isVisible || currentVersion != discoveryScanVersion.get()) {
                        return@update it
                    }
                    it.copy(
                        discovery =
                            it.discovery.copy(
                                isLoading = false,
                                errorMessage = error.message ?: "Discovery failed",
                                servers = emptyList(),
                            ),
                    )
                }
            }
            result.onSuccess { servers ->
                _uiState.update {
                    if (!it.discovery.isVisible || currentVersion != discoveryScanVersion.get()) {
                        return@update it
                    }
                    it.copy(
                        discovery =
                            it.discovery.copy(
                                isLoading = false,
                                errorMessage = null,
                                servers = mapServers(servers),
                            ),
                    )
                }
            }
        }
    }

    override fun connectDiscoveredServer(id: String) {
        val discovered = _uiState.value.discovery.servers.firstOrNull { it.id == id } ?: return

        if (discovered.source == DiscoverySource.LOCAL && !CodexRuntimeStartupPolicy.onDeviceBridgeEnabled()) {
            setUiError("On-device server is disabled for this build flavor")
            return
        }

        if (!discovered.hasCodexServer) {
            setUiError("Open the Litter Host app on the Mac, enable hosting, and try again.")
            return
        }

        _uiState.update {
            it.copy(
                discovery = it.discovery.copy(
                    connectingServerId = id,
                    errorMessage = null,
                ),
            )
        }

        serverManager.connectServer(discovered.toServerConfig()) { result ->
            result.onFailure { error ->
                _uiState.update {
                    it.copy(
                        discovery = it.discovery.copy(connectingServerId = null),
                    )
                }
                setUiError(error.message ?: "Connection failed")
            }
            result.onSuccess {
                _uiState.update {
                    it.copy(discovery = it.discovery.copy(isVisible = false, errorMessage = null, connectingServerId = null))
                }
                postConnectPrime()
            }
        }
    }

    override fun updateManualHost(value: String) {
        _uiState.update {
            it.copy(
                discovery = it.discovery.copy(manualHost = value),
            )
        }
    }

    override fun updateManualPort(value: String) {
        _uiState.update {
            it.copy(
                discovery = it.discovery.copy(manualPort = value),
            )
        }
    }

    override fun connectManualServer() {
        val snapshot = _uiState.value.discovery
        val host = snapshot.manualHost.trim()
        val port = snapshot.manualPort.trim().toIntOrNull()
        if (host.isEmpty() || port == null || port <= 0) {
            setUiError("Enter a valid host and port")
            return
        }

        _uiState.update {
            it.copy(
                discovery = it.discovery.copy(
                    connectingServerId = "manual",
                    errorMessage = null,
                ),
            )
        }

        val server =
            ServerConfig(
                id = "manual-$host:$port",
                name = host,
                host = host,
                port = port,
                source = ServerSource.MANUAL,
                hasCodexServer = true,
            )

        serverManager.connectServer(server) { result ->
            result.onFailure { error ->
                _uiState.update {
                    it.copy(
                        discovery = it.discovery.copy(connectingServerId = null),
                    )
                }
                setUiError(error.message ?: "Manual connection failed")
            }
            result.onSuccess {
                _uiState.update {
                    it.copy(
                        discovery =
                            it.discovery.copy(
                                isVisible = false,
                                errorMessage = null,
                                connectingServerId = null,
                                manualHost = "",
                                manualPort = "4222",
                            ),
                    )
                }
                postConnectPrime()
            }
        }
    }

    override fun searchComposerFiles(
        query: String,
        onComplete: (Result<List<FuzzyFileSearchResult>>) -> Unit,
    ) {
        val searchRoot = _uiState.value.currentCwd.trim().ifEmpty { "/" }
        serverManager.fuzzyFileSearch(
            query = query,
            roots = listOf(searchRoot),
            cancellationToken = "android-composer-file-search",
            onComplete = onComplete,
        )
    }

    override fun removeServer(serverId: String) {
        serverManager.removeServer(serverId)
        if (_uiState.value.connectedServers.size <= 1) {
            _uiState.update { it.copy(showAccount = false, showSettings = false) }
            openDiscovery()
        }
    }

    override fun clearUiError() {
        _uiState.update { it.copy(uiError = null) }
    }

    private fun connectAndPrime() {
        serverManager.reconnectSavedServers { result ->
            result.onFailure {
                openDiscovery()
            }
            result.onSuccess { connected ->
                if (connected.isEmpty()) {
                    openDiscovery()
                } else {
                    postConnectPrime()
                }
            }
        }
    }

    private fun postConnectPrime() {
        serverManager.loadModels { modelsResult ->
            modelsResult.onFailure { error ->
                setUiError(error.message ?: "Failed to load models")
            }
        }
        refreshSessions()
        serverManager.refreshAccountState { accountResult ->
            accountResult.onFailure { error ->
                setUiError(error.message ?: "Failed to refresh account")
            }
        }
    }

    private suspend fun runForegroundRefreshLoop() {
        while (scope.isActive) {
            serverManager.refreshSessions()
            delay(8_000)
        }
    }

    private fun loadRecentDirectoriesForServer(serverId: String): List<RecentDirectoryUiState> =
        recentDirectoryStore
            ?.listForServer(serverId = serverId)
            ?.map { it.toUiState() }
            .orEmpty()

    private fun loadDirectory(
        path: String,
        serverId: String,
        requestVersion: Int = directoryPickerRequestVersion.incrementAndGet(),
    ) {
        val normalized = path.trim().ifEmpty { "/" }
        _uiState.update {
            it.copy(
                directoryPicker =
                    it.directoryPicker.copy(
                        isVisible = true,
                        selectedServerId = serverId,
                        currentPath = normalized,
                        isLoading = true,
                        errorMessage = null,
                        entries = emptyList(),
                    ),
            )
        }

        serverManager.listDirectories(path = normalized, serverId = serverId) { result ->
            if (!isDirectoryPickerRequestCurrent(requestVersion, serverId)) {
                return@listDirectories
            }
            result.onFailure { error ->
                _uiState.update {
                    it.copy(
                        directoryPicker =
                            it.directoryPicker.copy(
                                isVisible = true,
                                selectedServerId = serverId,
                                currentPath = normalized,
                                isLoading = false,
                                entries = emptyList(),
                                errorMessage = error.message ?: "Failed to list directory",
                            ),
                    )
                }
            }
            result.onSuccess { directories ->
                _uiState.update {
                    it.copy(
                        directoryPicker =
                            it.directoryPicker.copy(
                                isVisible = true,
                                selectedServerId = serverId,
                                currentPath = normalized,
                                isLoading = false,
                                entries = directories,
                                errorMessage = null,
                            ),
                    )
                }
            }
        }
    }

    private fun reloadDirectoryPickerFromHome(serverId: String) {
        val requestVersion = directoryPickerRequestVersion.incrementAndGet()
        _uiState.update {
            it.copy(
                directoryPicker =
                    it.directoryPicker.copy(
                        isVisible = true,
                        selectedServerId = serverId,
                        currentPath = "",
                        entries = emptyList(),
                        isLoading = true,
                        errorMessage = null,
                    ),
            )
        }

        serverManager.resolveHomeDirectory(serverId = serverId) { result ->
            if (!isDirectoryPickerRequestCurrent(requestVersion, serverId)) {
                return@resolveHomeDirectory
            }
            val home =
                result
                    .getOrDefault("/")
                    .trim()
                    .ifEmpty { "/" }
            loadDirectory(path = home, serverId = serverId, requestVersion = requestVersion)
        }
    }

    private fun isDirectoryPickerRequestCurrent(
        requestVersion: Int,
        serverId: String,
    ): Boolean {
        if (directoryPickerRequestVersion.get() != requestVersion) {
            return false
        }
        val picker = _uiState.value.directoryPicker
        return picker.isVisible && picker.selectedServerId == serverId
    }

    private fun mergeBackendState(backend: AppState) {
        val activeThread = backend.activeThread
        val activeServerId = backend.activeServerId ?: backend.activeThreadKey?.serverId ?: backend.servers.firstOrNull()?.id
        val accountState = backend.activeAccount
        var pickerFallbackServerId: String? = null
        var shouldClosePickerForNoServers = false
        _uiState.update { current ->
            var nextDirectoryPicker = current.directoryPicker
            if (nextDirectoryPicker.isVisible) {
                val resolvedServerId =
                    resolveDirectoryPickerDefaultServerId(
                        connectedServers = backend.servers,
                        activeServerId = activeServerId,
                        preferredServerId = nextDirectoryPicker.selectedServerId,
                    )
                if (resolvedServerId == null) {
                    shouldClosePickerForNoServers = true
                    nextDirectoryPicker =
                        nextDirectoryPicker.copy(
                            isVisible = false,
                            selectedServerId = null,
                            currentPath = "",
                            entries = emptyList(),
                            recentDirectories = emptyList(),
                            isLoading = false,
                            errorMessage = null,
                            searchQuery = "",
                            showHiddenDirectories = false,
                        )
                } else if (resolvedServerId != nextDirectoryPicker.selectedServerId) {
                    pickerFallbackServerId = resolvedServerId
                    nextDirectoryPicker =
                        nextDirectoryPicker.copy(
                            selectedServerId = resolvedServerId,
                            currentPath = "",
                            entries = emptyList(),
                            recentDirectories = loadRecentDirectoriesForServer(resolvedServerId),
                            isLoading = true,
                            errorMessage = null,
                            searchQuery = "",
                            showHiddenDirectories = false,
                        )
                }
            }
            current.copy(
                connectionStatus = backend.connectionStatus,
                connectionError = backend.connectionError,
                connectedServers = backend.servers,
                activeServerId = activeServerId,
                serverCount = backend.servers.size,
                models = backend.availableModels,
                selectedModelId = backend.selectedModel.modelId,
                selectedReasoningEffort = backend.selectedModel.reasoningEffort,
                sessions = backend.threads,
                activeThreadKey = backend.activeThreadKey,
                messages = activeThread?.messages ?: emptyList(),
                toolTargetLabelsById = backend.toolTargetLabelsById,
                isSending = activeThread?.status == ThreadStatus.THINKING,
                currentCwd = backend.currentCwd,
                accountState = accountState,
                activePendingApproval = backend.activePendingApproval,
                showSettings = current.showSettings,
                showAccount = current.showAccount,
                accountOpenedFromSettings = current.accountOpenedFromSettings,
                directoryPicker = nextDirectoryPicker,
            )
        }

        if (shouldClosePickerForNoServers) {
            directoryPickerRequestVersion.incrementAndGet()
            setUiError("No connected server available for new session")
            openDiscovery()
            return
        }

        pickerFallbackServerId?.let { fallbackServerId ->
            reloadDirectoryPickerFromHome(fallbackServerId)
        }
    }

    private fun resolveDirectoryPickerDefaultServerId(
        connectedServers: List<ServerConfig>,
        activeServerId: String?,
        preferredServerId: String? = null,
    ): String? {
        val connectedServerIds = connectedServers.map { it.id }
        if (connectedServerIds.isEmpty()) {
            return null
        }
        preferredServerId?.takeIf { connectedServerIds.contains(it) }?.let { return it }
        activeServerId?.takeIf { connectedServerIds.contains(it) }?.let { return it }
        if (connectedServerIds.size == 1) {
            return connectedServerIds.first()
        }
        return connectedServerIds.first()
    }

    private fun parseSlashCommandName(text: String): String? {
        val firstLine = text.lineSequence().firstOrNull()?.trim().orEmpty()
        if (!firstLine.startsWith("/")) {
            return null
        }
        val command = firstLine.substringAfter('/').substringBefore(' ').trim()
        if (command.isEmpty() || command.contains('/')) {
            return null
        }
        return command.lowercase()
    }

    private fun setUiError(message: String) {
        _uiState.update { it.copy(uiError = message) }
    }

    private fun DiscoveredServer.toUi(): UiDiscoveredServer =
        UiDiscoveredServer(
            id = id,
            name = name,
            host = host,
            port = port,
            source = source,
            hasCodexServer = hasCodexServer,
        )

    private fun UiDiscoveredServer.toServerConfig(): ServerConfig =
        ServerConfig(
            id = id,
            name = name,
            host = host,
            port = port,
            source = source.toStateSource(),
            hasCodexServer = hasCodexServer,
        )

    private fun DiscoverySource.toStateSource(): ServerSource =
        when (this) {
            DiscoverySource.LOCAL -> ServerSource.LOCAL
            DiscoverySource.BUNDLED -> ServerSource.BUNDLED
            DiscoverySource.BONJOUR -> ServerSource.BONJOUR
            DiscoverySource.SSH -> ServerSource.SSH
            DiscoverySource.TAILSCALE -> ServerSource.TAILSCALE
            DiscoverySource.MANUAL -> ServerSource.MANUAL
            DiscoverySource.LAN -> ServerSource.REMOTE
        }

    private fun RecentDirectoryEntry.toUiState(): RecentDirectoryUiState =
        RecentDirectoryUiState(
            path = path,
            lastUsedAtEpochMillis = lastUsedAtEpochMillis,
            useCount = useCount,
        )
}

@Composable
fun rememberLitterAppState(
    serverManager: ServerManager,
): LitterAppState {
    val appContext = LocalContext.current.applicationContext
    val discoveryService = androidx.compose.runtime.remember(appContext) { ServerDiscoveryService(appContext) }
    val recentDirectoryStore = androidx.compose.runtime.remember(appContext) { RecentDirectoryStore(appContext) }
    val appState =
        androidx.compose.runtime.remember(serverManager, discoveryService, recentDirectoryStore) {
            DefaultLitterAppState(
                appContext = appContext,
                serverManager = serverManager,
                discoveryService = discoveryService,
                recentDirectoryStore = recentDirectoryStore,
            )
        }
    androidx.compose.runtime.DisposableEffect(appState) {
        onDispose { appState.close() }
    }
    return appState
}
