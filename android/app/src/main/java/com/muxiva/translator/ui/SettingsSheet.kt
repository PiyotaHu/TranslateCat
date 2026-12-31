package com.muxiva.translator.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.muxiva.translator.model.AliyunRegion
import com.muxiva.translator.model.TranslatorConfig
import com.muxiva.translator.model.TranslatorModelProfile
import com.muxiva.translator.model.TtsVoice
import com.muxiva.translator.ui.theme.GlassColors

/**
 * Clean light-blue frosted bottom sheet for DashScope credentials, voice, sensitivity, and model selection.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsSheet(
    currentConfig: TranslatorConfig,
    usingRustCore: Boolean,
    onDismiss: () -> Unit,
    onSave: (TranslatorConfig) -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var region by remember(currentConfig) { mutableStateOf(currentConfig.region) }
    var model by remember(currentConfig) { mutableStateOf(currentConfig.modelProfile) }
    var apiKey by remember(currentConfig) { mutableStateOf(currentConfig.apiKey) }
    var workspaceId by remember(currentConfig) { mutableStateOf(currentConfig.workspaceId) }
    var customBaseUrl by remember(currentConfig) { mutableStateOf(currentConfig.customBaseUrl) }
    var ttsVoice by remember(currentConfig) { mutableStateOf(currentConfig.ttsVoice) }
    var inboundThreshold by remember(currentConfig) { mutableStateOf(currentConfig.inboundThreshold) }
    var enhancedDenoise by remember(currentConfig) { mutableStateOf(currentConfig.enhancedDenoise) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = Color(0xF0EAF4FF),
        shape = RoundedCornerShape(topStart = 30.dp, topEnd = 30.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "设置",
                    color = GlassColors.InkPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    text = if (usingRustCore) "Muxiva Rust" else "Muxiva Core",
                    color = GlassColors.AccentBlue,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                )
            }

            SectionLabel("模型")
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                TranslatorModelProfile.entries.forEach { option ->
                    SelectableRow(
                        label = option.displayName,
                        selected = model == option,
                        onClick = { model = option },
                    )
                }
            }

            SectionLabel("播报音色（沉稳语气）")
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                TtsVoice.entries.forEach { option ->
                    val selected = ttsVoice == option
                    val shape = RoundedCornerShape(14.dp)
                    Row(
                        modifier = Modifier
                            .weight(1f)
                            .clip(shape)
                            .background(if (selected) Color(0xD9FFFFFF) else Color(0x80FFFFFF))
                            .border(
                                1.dp,
                                if (selected) GlassColors.AccentBlue.copy(alpha = 0.65f) else Color(0xAAFFFFFF),
                                shape,
                            )
                            .clickable { ttsVoice = option }
                            .padding(vertical = 10.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = option.displayName,
                            color = if (selected) GlassColors.AccentBlue else GlassColors.InkPrimary,
                            fontSize = 12.sp,
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        )
                    }
                }
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xB8FFFFFF))
                    .border(1.dp, Color(0xAAFFFFFF), RoundedCornerShape(16.dp))
                    .padding(horizontal = 14.dp, vertical = 10.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "上方收音门槛（防误触）",
                        color = GlassColors.InkPrimary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                    Text(
                        text = String.format("%.2f", inboundThreshold),
                        color = GlassColors.AccentBlue,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                Slider(
                    value = inboundThreshold,
                    onValueChange = { inboundThreshold = it },
                    valueRange = 0.02f..0.18f,
                    colors = SliderDefaults.colors(
                        thumbColor = GlassColors.AccentBlue,
                        activeTrackColor = GlassColors.AccentBlue,
                    ),
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text("更灵敏", color = GlassColors.InkSecondary, fontSize = 11.sp)
                    Text("防误触更强", color = GlassColors.InkSecondary, fontSize = 11.sp)
                }
            }

            SectionLabel("区域端点")
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                AliyunRegion.entries.forEach { option ->
                    SelectableRow(
                        label = option.displayName,
                        selected = region == option,
                        onClick = { region = option },
                    )
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xB8FFFFFF))
                    .border(1.dp, Color(0xAAFFFFFF), RoundedCornerShape(16.dp))
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "增强降噪 + 回声消除 (AEC)",
                        color = GlassColors.InkPrimary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                    Text(
                        text = "80Hz 低切滤波 · 自适应环境降噪 · 硬件 AEC/AGC",
                        color = GlassColors.InkSecondary,
                        fontSize = 11.sp,
                    )
                }
                Switch(
                    checked = enhancedDenoise,
                    onCheckedChange = { enhancedDenoise = it },
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = Color.White,
                        checkedTrackColor = GlassColors.AccentBlue,
                    ),
                )
            }

            SectionLabel("阿里云百炼凭证（已自动预填，仅本地加密存储）")
            val fieldColors = OutlinedTextFieldDefaults.colors(
                focusedContainerColor = Color(0xCCFFFFFF),
                unfocusedContainerColor = Color(0xAAFFFFFF),
                focusedBorderColor = GlassColors.AccentBlue,
                unfocusedBorderColor = Color(0x99FFFFFF),
                focusedTextColor = GlassColors.InkPrimary,
                unfocusedTextColor = GlassColors.InkPrimary,
            )

            OutlinedTextField(
                value = workspaceId,
                onValueChange = { workspaceId = it },
                label = { Text("Workspace ID（可选，默认直连无需填写）", fontSize = 12.sp) },
                placeholder = { Text("留空即可直连 dashscope.aliyuncs.com", fontSize = 12.sp) },
                singleLine = true,
                shape = RoundedCornerShape(16.dp),
                colors = fieldColors,
                modifier = Modifier.fillMaxWidth(),
            )

            OutlinedTextField(
                value = apiKey,
                onValueChange = { apiKey = it },
                label = { Text("API Key", fontSize = 12.sp) },
                placeholder = { Text("sk-...", fontSize = 12.sp) },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                shape = RoundedCornerShape(16.dp),
                colors = fieldColors,
                modifier = Modifier.fillMaxWidth(),
            )

            OutlinedTextField(
                value = customBaseUrl,
                onValueChange = { customBaseUrl = it },
                label = { Text("HTTP Base URL（可选，级联模式使用）", fontSize = 12.sp) },
                placeholder = { Text(region.defaultHttpBaseUrl, fontSize = 12.sp) },
                singleLine = true,
                shape = RoundedCornerShape(16.dp),
                colors = fieldColors,
                modifier = Modifier.fillMaxWidth(),
            )

            Button(
                onClick = {
                    onSave(
                        currentConfig.copy(
                            region = region,
                            modelProfile = model,
                            apiKey = apiKey,
                            workspaceId = workspaceId,
                            customBaseUrl = customBaseUrl,
                            ttsVoice = ttsVoice,
                            inboundThreshold = inboundThreshold,
                            enhancedDenoise = enhancedDenoise,
                        ),
                    )
                    onDismiss()
                },
                colors = ButtonDefaults.buttonColors(containerColor = GlassColors.AccentBlue),
                shape = RoundedCornerShape(18.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(50.dp),
            ) {
                Text("保存", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            }

            Spacer(modifier = Modifier.height(10.dp))
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(
        text = text,
        color = GlassColors.InkSecondary,
        fontSize = 12.sp,
        fontWeight = FontWeight.Medium,
    )
}

@Composable
private fun SelectableRow(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (selected) Color(0xD9FFFFFF) else Color(0x80FFFFFF))
            .border(
                width = 1.dp,
                color = if (selected) GlassColors.AccentBlue.copy(alpha = 0.55f) else Color(0xAAFFFFFF),
                shape = shape,
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(
            selected = selected,
            onClick = onClick,
            colors = RadioButtonDefaults.colors(selectedColor = GlassColors.AccentBlue),
        )
        Text(
            text = label,
            color = GlassColors.InkPrimary,
            fontSize = 13.sp,
            fontWeight = if (selected) FontWeight.Medium else FontWeight.Normal,
        )
    }
}
