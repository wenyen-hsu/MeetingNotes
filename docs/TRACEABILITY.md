# 實測對照表 → 測試（TRACEABILITY，D-09）

由開發書附錄 A 補上實際測試檔案與方法名。測試方法命名 `test_<案例編號>_<描述>`。

| 實測證據 | 設計決策 | 測試（檔案::方法） | 真機驗收 |
|---|---|---|---|
| E-01 Interactions API 唯一實測 diarization＋timestamps；generateContent 僅簡單案例 | 轉錄只用 Interactions；摘要另用 generateContent | `GeminiClientRequestTests.swift`::`test_G01_standardRequestMatchesSpec`<br>`GeminiClientRequestTests.swift`::`test_G11_modeFields`<br>`MeetingSummaryTests.swift`::`test_S01_defaultTemplateRequest` | A-17 |
| E-02 真人語音全簡體；`cmn-Hans-CN` 強制簡體；`zh-TW` 未驗 | OpenCC `s2twp`；`ForbiddenLanguageCodes`；預設不送 `language_codes` | `OpenCCPostProcessorTests.swift`::`test_O01_software`<br>`OpenCCPostProcessorTests.swift`::`test_O02_information`<br>`OpenCCPostProcessorTests.swift`::`test_O03_default`<br>`OpenCCPostProcessorTests.swift`::`test_O04_network`<br>`OpenCCPostProcessorTests.swift`::`test_O05_chip`<br>`OpenCCPostProcessorTests.swift`::`test_O06_backend`<br>`OpenCCPostProcessorTests.swift`::`test_O07_realOutputSentence`<br>`OpenCCPostProcessorTests.swift`::`test_O08_programCode`<br>`OpenCCPostProcessorTests.swift`::`test_O09_batchTaiwanTerms`<br>`OpenCCPostProcessorTests.swift`::`test_O10_englishAndPunctuationUnchanged`<br>`OpenCCPostProcessorTests.swift`::`test_O11_realSentence`<br>`OpenCCPostProcessorTests.swift`::`test_O12_realLongSentence`<br>`OpenCCPostProcessorTests.swift`::`test_O13_idempotentOnTraditional`<br>`OpenCCPostProcessorTests.swift`::`test_O14_passthroughWhenDisabled`<br>`OpenCCPostProcessorTests.swift`::`test_O15_segmentLevelConversion`<br>`OpenCCPostProcessorTests.swift`::`test_O16_rawTextPreserved`<br>`OpenCCPostProcessorTests.swift`::`test_O17_degradedFallbackIsDetectable`<br>`OpenCCPostProcessorTests.swift`::`test_O18_edgeInputs`<br>`OpenCCPostProcessorTests.swift`::`test_O19_summaryFieldsConverted`<br>`GeminiClientRequestTests.swift`::`test_G03_noLanguageCodesByDefault`<br>`GeminiClientRequestTests.swift`::`test_G04_forbiddenLanguageCodeThrowsWithoutHTTP`<br>`GeminiClientRequestTests.swift`::`test_G05_zhTWHint` | A-11 |
| E-03 `custom_vocabulary` 合成語音 25%→100% | 詞彙設定頁＋1,000 上限＋請求防呆 | `GeminiClientRequestTests.swift`::`test_G06_vocabularyNormalizationAndPlacement`<br>`KeychainAndSettingsTests.swift`::`test_K13_vocabularyLimit` | A-16 |
| E-04 中英夾雜 | 詞彙＋忽略 `language_code` | `TranscriptParsingTests.swift`::`test_P06_mixedEnglishFX3` | A-05、A-16 |
| E-05 diarization 3 人、≤180 s；同檔重跑決定性 | 僅作為可重現；不當跨段穩定 | `TranscriptAssemblerTests.swift`::`test_T08_reassembleWithoutAPI`<br>`ChunkingAndStitchingTests.swift`::`test_C25_deterministicAndOrderIndependent` | A-14 |
| E-06 跨段編號重排；重疊對應 99.77%／100% | 預設重疊 30；以重疊區證據對應；不猜；needsReview | `ChunkingAndStitchingTests.swift`::`test_C11_swappedLabelsS1`<br>`ChunkingAndStitchingTests.swift`::`test_C12_goldenMatrix`<br>`ChunkingAndStitchingTests.swift`::`test_C13_noSwapS2`<br>`ChunkingAndStitchingTests.swift`::`test_C14_threeChunkChainS3`<br>`ChunkingAndStitchingTests.swift`::`test_C15_speakerSilentInOverlapS4`<br>`ChunkingAndStitchingTests.swift`::`test_C16_silentOverlapS5`<br>`ChunkingAndStitchingTests.swift`::`test_C17_singleSpeakerInOverlapS6`<br>`ChunkingAndStitchingTests.swift`::`test_C18_crossTalkS7`<br>`ChunkingAndStitchingTests.swift`::`test_C19_evidenceThresholdS8`<br>`ChunkingAndStitchingTests.swift`::`test_C22_missingSpeakerVsLabelS9`<br>`ChunkingAndStitchingTests.swift`::`test_C23_assignmentPropertyTest`<br>`ChunkingAndStitchingTests.swift`::`test_C24_manySpeakersAllowed`<br>`ChunkingAndStitchingTests.swift`::`test_C27_seamDeduplicationS11`<br>`ChunkingAndStitchingTests.swift`::`test_C28_seamSelection`<br>`ChunkingAndStitchingTests.swift`::`test_C29_overlapTextConsistency`<br>`ChunkingAndStitchingTests.swift`::`test_C31_lowOverlapWarning`<br>`ChunkingAndStitchingTests.swift`::`test_I02_multiChunkPipeline` | A-14、A-15 |
| E-07 m4a／wav／aac／inline 通過；CAF 需 `audio/x-caf` | m4a 錄音；明示 `audio/m4a`；未測格式先轉 m4a | `GeminiClientRequestTests.swift`::`test_G08_mimeTypes`<br>`GeminiClientRequestTests.swift`::`test_G09_filesAPIFlow`<br>`GeminiClientRequestTests.swift`::`test_G10_inlineOnlyForSmallFiles` | A-05、A-09、A-10 |
| E-08 Files API 流程與 DELETE | resumable 上傳、用完刪除 | `GeminiClientRequestTests.swift`::`test_G09_filesAPIFlow`<br>`GeminiClientRequestTests.swift`::`test_G24_pollUntilActive`<br>`PipelineIntegrationTests.swift`::`test_I04_cancelDeletesUploadedFiles` | A-27、A-33 |
| E-09 schema 陷阱 | 容錯 parser | `TranscriptParsingTests.swift`::`test_P01_multispeakerFX1`<br>`TranscriptParsingTests.swift`::`test_P02_eightSpeakers`<br>`TranscriptParsingTests.swift`::`test_P03_wholeSecondDuration`<br>`TranscriptParsingTests.swift`::`test_P04_durationTable`<br>`TranscriptParsingTests.swift`::`test_P05_malformedDurations`<br>`TranscriptParsingTests.swift`::`test_P06_mixedEnglishFX3`<br>`TranscriptParsingTests.swift`::`test_P07_utf8ByteOffsetsWithEmoji`<br>`TranscriptParsingTests.swift`::`test_P08_singleSpeakerNoSpeakerFieldFX4`<br>`TranscriptParsingTests.swift`::`test_P09_noTimestampsFX5`<br>`TranscriptParsingTests.swift`::`test_P10_emptyTranscriptIsNotError`<br>`TranscriptParsingTests.swift`::`test_P11_unknownKeysIgnored`<br>`TranscriptParsingTests.swift`::`test_P12_invalidByteOffsetsFallback`<br>`TranscriptParsingTests.swift`::`test_P13_indexTextMismatchPrefersAnnotationText`<br>`TranscriptParsingTests.swift`::`test_P14_incompleteStatusThrows`<br>`TranscriptParsingTests.swift`::`test_P15_usageByModality`<br>`TranscriptParsingTests.swift`::`test_P16_partialSpeakerMissing`<br>`TranscriptParsingTests.swift`::`test_P17_unsortedAnnotationsAreSorted`<br>`TranscriptParsingTests.swift`::`test_P18_nonMonotonicTimestampClamped`<br>`TranscriptParsingTests.swift`::`test_P19_chunkOffsetApplied`<br>`TranscriptParsingTests.swift`::`test_P20_unexpectedSpeakerFormat`<br>`TranscriptParsingTests.swift`::`test_P21_threeThousandAnnotations`<br>`TranscriptParsingTests.swift`::`test_P22_firstModelOutputStep` | – |
| E-10 錯誤格式僅 1 例 | 錯誤解析容忍多形態 | `GeminiClientRequestTests.swift`::`test_G13_badRequestNoRetry`<br>`GeminiClientRequestTests.swift`::`test_G14_authenticationNoRetry`<br>`GeminiClientRequestTests.swift`::`test_G15_rateLimitBackoff`<br>`GeminiClientRequestTests.swift`::`test_G16_serverErrorBackoffThenSuccess`<br>`GeminiClientRequestTests.swift`::`test_G17_networkErrorsRetryCancellationPropagates`<br>`GeminiClientRequestTests.swift`::`test_G18_decodingAndPayloadTooLarge`<br>`GeminiClientRequestTests.swift`::`test_G19_errorBodyShapes` | – |
| E-11 速度 | 逾時設定 | `GeminiClientRequestTests.swift`::`test_G25_timeouts` | A-12 |
| E-12 費率與成本為推算 | 估算標註「非帳單」 | `GeminiClientRequestTests.swift`::`test_G22_costFromUsage`<br>`PipelineIntegrationTests.swift`::`test_I06_costEstimate` | A-31 |
| E-13 無法判定金鑰層級 | 只做 UI 提醒；不宣稱偵測 | `KeychainAndSettingsTests.swift`::`test_K14_paidTierWarningVerbatim`<br>`MeetingNotesUITests.swift`::`test_U01_paidTierWarningOnTop` | A-03、A-32 |
| E-13 `store:false` 被接受 | 一律 `store:false` | `GeminiClientRequestTests.swift`::`test_G01_standardRequestMatchesSpec`<br>`GeminiClientRequestTests.swift`::`test_G12_storeAlwaysFalse` | A-33 |
| E-14 官方：diarization ≤15 分、≤8 人、Smart 不相容 | 切片模組、`verbatim`；可移除 | `ChunkingAndStitchingTests.swift`::`test_C01_shortFileNotChunked`<br>`ChunkingAndStitchingTests.swift`::`test_C02_exactly900NotChunked`<br>`ChunkingAndStitchingTests.swift`::`test_C03_901TwoChunks`<br>`ChunkingAndStitchingTests.swift`::`test_C04_1800ThreeChunks`<br>`ChunkingAndStitchingTests.swift`::`test_C05_3600FiveChunksBillingRatio`<br>`ChunkingAndStitchingTests.swift`::`test_C06_overlapVariants`<br>`ChunkingAndStitchingTests.swift`::`test_C07_settingsClamping`<br>`ChunkingAndStitchingTests.swift`::`test_C08_planPropertyTest`<br>`ChunkingAndStitchingTests.swift`::`test_C09_exportRealM4AChunks`<br>`ChunkingAndStitchingTests.swift`::`test_C10_wholeFileExportReturnsOriginal`<br>`PipelineIntegrationTests.swift`::`test_C20_chunkingDisabledSingleCall`<br>`PipelineIntegrationTests.swift`::`test_C21_injectedStrategiesUsed`<br>`ChunkingAndStitchingTests.swift`::`test_C30_removabilityScriptPresent` | A-34 |

## 全部案例 → 測試方法（D-04）

| 案例 | 測試方法 | 檔案 |
|---|---|---|
| C-01 | `test_C01_shortFileNotChunked` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-02 | `test_C02_exactly900NotChunked` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-03 | `test_C03_901TwoChunks` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-04 | `test_C04_1800ThreeChunks` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-05 | `test_C05_3600FiveChunksBillingRatio` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-06 | `test_C06_overlapVariants` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-07 | `test_C07_settingsClamping` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-08 | `test_C08_planPropertyTest` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-09 | `test_C09_exportRealM4AChunks` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-10 | `test_C10_wholeFileExportReturnsOriginal` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-11 | `test_C11_swappedLabelsS1` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-12 | `test_C12_goldenMatrix` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-13 | `test_C13_noSwapS2` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-14 | `test_C14_threeChunkChainS3` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-15 | `test_C15_speakerSilentInOverlapS4` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-16 | `test_C16_silentOverlapS5` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-17 | `test_C17_singleSpeakerInOverlapS6` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-18 | `test_C18_crossTalkS7` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-19 | `test_C19_evidenceThresholdS8` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-20 | `test_C20_chunkingDisabledSingleCall` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| C-21 | `test_C21_injectedStrategiesUsed` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| C-22 | `test_C22_missingSpeakerVsLabelS9` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-23 | `test_C23_assignmentPropertyTest` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-24 | `test_C24_manySpeakersAllowed` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-25 | `test_C25_deterministicAndOrderIndependent` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-26 | `test_C26_outputInvariants` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-27 | `test_C27_seamDeduplicationS11` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-28 | `test_C28_seamSelection` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-29 | `test_C29_overlapTextConsistency` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-30 | `test_C30_removabilityScriptPresent` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| C-31 | `test_C31_lowOverlapWarning` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| G-01 | `test_G01_standardRequestMatchesSpec` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-02 | `test_G02_keyOnlyInHeader` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-03 | `test_G03_noLanguageCodesByDefault` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-04 | `test_G04_forbiddenLanguageCodeThrowsWithoutHTTP` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-05 | `test_G05_zhTWHint` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-06 | `test_G06_vocabularyNormalizationAndPlacement` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-07 | `test_G07_modelIDFromSettings` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-08 | `test_G08_mimeTypes` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-09 | `test_G09_filesAPIFlow` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-10 | `test_G10_inlineOnlyForSmallFiles` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-11 | `test_G11_modeFields` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-12 | `test_G12_storeAlwaysFalse` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-13 | `test_G13_badRequestNoRetry` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-14 | `test_G14_authenticationNoRetry` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-15 | `test_G15_rateLimitBackoff` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-16 | `test_G16_serverErrorBackoffThenSuccess` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-17 | `test_G17_networkErrorsRetryCancellationPropagates` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-18 | `test_G18_decodingAndPayloadTooLarge` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-19 | `test_G19_errorBodyShapes` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-20 | `test_G20_redactor` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-21 | `test_G21_testConnection` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-22 | `test_G22_costFromUsage` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-23 | `test_G23_sequentialChunksByDefault` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-24 | `test_G24_pollUntilActive` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| G-25 | `test_G25_timeouts` | `Packages/MeetingKit/Tests/GeminiClientRequestTests/GeminiClientRequestTests.swift` |
| I-01 | `test_I01_singleChunkEndToEnd` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| I-02 | `test_I02_multiChunkPipeline` | `Packages/MeetingKit/Tests/ChunkingAndStitchingTests/ChunkingAndStitchingTests.swift` |
| I-03 | `test_I03_retryOnlyFailedChunk` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| I-04 | `test_I04_cancelDeletesUploadedFiles` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| I-05 | `test_I05_resumeAfterRestart` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| I-06 | `test_I06_costEstimate` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| I-07 | `test_I07_noRealNetwork` | `Packages/MeetingKit/Tests/PipelineIntegrationTests/PipelineIntegrationTests.swift` |
| K-01 | `test_K01_saveLoadDelete` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-02 | `test_K02_overwrite` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-03 | `test_K03_missingReturnsNil` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-04 | `test_K04_itemAttributes` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-05 | `test_K05_keyNotInUserDefaultsOrSettings` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-06 | `test_K06_noKeyInAnyFile` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-07 | `test_K07_secretStringRedaction` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-08 | `test_K08_logsContainNoSecretsOrContent` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-09 | `test_K09_errorMessagesRedacted` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-10 | `test_K10_settingsRoundTrip` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-11 | `test_K11_defaults` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-12 | `test_K12_validationRejectsBadModelIDs` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-13 | `test_K13_vocabularyLimit` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-14 | `test_K14_paidTierWarningVerbatim` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-15 | `test_K15_keychainUnavailableNoFallback` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-16 | `test_K16_newerSettingsSchemaReadOnly` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| K-17 | `test_K17_privacyFlags` | `Packages/MeetingKit/Tests/KeychainAndSettingsTests/KeychainAndSettingsTests.swift` |
| L-01 | `test_L01_saveLoadRoundTrip` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-02 | `test_L02_atomicWriteFailureKeepsOriginal` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-03 | `test_L03_newerSchemaReadOnly` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-04 | `test_L04_deleteRemovesEverything` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-04 | `test_L04_trashAndRestoreForUndo` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-05 | `test_L05_markdownGolden` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-06 | `test_L06_exportSafety` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-07 | `test_L07_resummarizeOnlyWritesSummary` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-08 | `test_L08_rawResponsePerChunk` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| L-09 | `test_L09_chunkFilesDeletedByDefault` | `Packages/MeetingKit/Tests/PersistenceAndExportTests/PersistenceAndExportTests.swift` |
| O-01 | `test_O01_software` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-02 | `test_O02_information` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-03 | `test_O03_default` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-04 | `test_O04_network` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-05 | `test_O05_chip` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-06 | `test_O06_backend` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-07 | `test_O07_realOutputSentence` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-08 | `test_O08_programCode` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-09 | `test_O09_batchTaiwanTerms` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-10 | `test_O10_englishAndPunctuationUnchanged` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-11 | `test_O11_realSentence` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-12 | `test_O12_realLongSentence` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-13 | `test_O13_idempotentOnTraditional` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-14 | `test_O14_passthroughWhenDisabled` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-15 | `test_O15_segmentLevelConversion` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-16 | `test_O16_rawTextPreserved` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-17 | `test_O17_degradedFallbackIsDetectable` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-18 | `test_O18_edgeInputs` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| O-19 | `test_O19_summaryFieldsConverted` | `Packages/MeetingKit/Tests/OpenCCPostProcessorTests/OpenCCPostProcessorTests.swift` |
| P-01 | `test_P01_multispeakerFX1` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-02 | `test_P02_eightSpeakers` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-03 | `test_P03_wholeSecondDuration` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-04 | `test_P04_durationTable` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-05 | `test_P05_malformedDurations` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-06 | `test_P06_mixedEnglishFX3` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-07 | `test_P07_utf8ByteOffsetsWithEmoji` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-08 | `test_P08_singleSpeakerNoSpeakerFieldFX4` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-09 | `test_P09_noTimestampsFX5` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-10 | `test_P10_emptyTranscriptIsNotError` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-11 | `test_P11_unknownKeysIgnored` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-12 | `test_P12_invalidByteOffsetsFallback` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-13 | `test_P13_indexTextMismatchPrefersAnnotationText` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-14 | `test_P14_incompleteStatusThrows` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-15 | `test_P15_usageByModality` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-16 | `test_P16_partialSpeakerMissing` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-17 | `test_P17_unsortedAnnotationsAreSorted` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-18 | `test_P18_nonMonotonicTimestampClamped` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-19 | `test_P19_chunkOffsetApplied` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-20 | `test_P20_unexpectedSpeakerFormat` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-21 | `test_P21_threeThousandAnnotations` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| P-22 | `test_P22_firstModelOutputStep` | `Packages/MeetingKit/Tests/TranscriptParsingTests/TranscriptParsingTests.swift` |
| S-01 | `test_S01_defaultTemplateRequest` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-02 | `test_S02_modelIDInPath` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-03 | `test_S03_validJSON` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-04 | `test_S04_fencedJSON` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-05 | `test_S05_missingFieldsDefault` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-06 | `test_S06_invalidJSONRetryThenUnstructured` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-07 | `test_S07_longTranscriptChunked` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-08 | `test_S08_customPromptCannotOverrideRules` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-09 | `test_S09_needsReviewSpeakerMarked` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-10 | `test_S10_transcriptLineFormat` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| S-11 | `test_S11_fallbackWithoutSchemaOn400` | `Packages/MeetingKit/Tests/MeetingSummaryTests/MeetingSummaryTests.swift` |
| T-01 | `test_T01_speakerChangeSplits` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-02 | `test_T02_gapThreshold` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-03 | `test_T03_softSplitAtSentenceEnd` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-04 | `test_T04_hardSplitAt60s` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-05 | `test_T05_rawTextKeepsSeparators` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-06 | `test_T06_manualMergeAndUndo` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-07 | `test_T07_renameAppliesEverywhere` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-08 | `test_T08_reassembleWithoutAPI` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| T-09 | `test_T09_needsReviewPropagation` | `Packages/MeetingKit/Tests/TranscriptAssemblerTests/TranscriptAssemblerTests.swift` |
| U-01 | `test_U01_paidTierWarningOnTop` | `AppUITests/MeetingNotesUITests.swift` |
| U-02 | `test_U02_secureKeyFieldAndMask` | `AppUITests/MeetingNotesUITests.swift` |
| U-03 | `test_U03_vocabularyCounter` | `AppUITests/MeetingNotesUITests.swift` |
| U-04 | `test_U04_mockSmokeFlow` | `AppUITests/MeetingNotesUITests.swift` |
| U-05 | `test_U05_chunkFieldsDisabledWhenChunkingOff` | `AppUITests/MeetingNotesUITests.swift` |

共 155 個案例編號，全部有對應測試方法。
