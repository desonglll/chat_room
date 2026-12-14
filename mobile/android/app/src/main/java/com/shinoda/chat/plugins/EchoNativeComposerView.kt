package com.shinoda.chat.plugins

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.transition.AutoTransition
import android.transition.TransitionManager
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.isVisible
import com.getcapacitor.JSObject
import com.shinoda.chat.R

data class NativeComposerTheme(
    val bg: Int,
    val surface: Int,
    val fieldBg: Int,
    val text: Int,
    val secondaryText: Int,
    val accent: Int,
    val divider: Int,
    val danger: Int,
    val isDark: Boolean,
) {
    companion object {
        val DEFAULT_DARK = NativeComposerTheme(
            bg = Color.parseColor("#181818"),
            surface = Color.parseColor("#212121"),
            fieldBg = Color.parseColor("#2c2c2e"),
            text = Color.WHITE,
            secondaryText = Color.parseColor("#aaaaaa"),
            accent = Color.parseColor("#8774e1"),
            divider = Color.parseColor("#0f0f0f"),
            danger = Color.parseColor("#ff595a"),
            isDark = true,
        )

        val DEFAULT_LIGHT = NativeComposerTheme(
            bg = Color.WHITE,
            surface = Color.WHITE,
            fieldBg = Color.parseColor("#f1f3f5"),
            text = Color.BLACK,
            secondaryText = Color.parseColor("#707579"),
            accent = Color.parseColor("#3390ec"),
            divider = Color.parseColor("#dfe1e5"),
            danger = Color.parseColor("#dc2e2f"),
            isDark = false,
        )

        fun parse(raw: JSObject?): NativeComposerTheme? {
            raw ?: return null
            val isDark = raw.optBoolean("isDark", true)
            val fallback = if (isDark) DEFAULT_DARK else DEFAULT_LIGHT
            return NativeComposerTheme(
                bg = parseHex(raw.optString("bg"), fallback.bg),
                surface = parseHex(raw.optString("surface"), fallback.surface),
                fieldBg = parseHex(raw.optString("fieldBg"), fallback.fieldBg),
                text = parseHex(raw.optString("text"), if (isDark) Color.WHITE else Color.BLACK),
                secondaryText = parseHex(raw.optString("secondaryText"), fallback.secondaryText),
                accent = parseHex(raw.optString("accent"), fallback.accent),
                divider = parseHex(raw.optString("divider"), fallback.divider),
                danger = parseHex(raw.optString("danger"), fallback.danger),
                isDark = isDark,
            )
        }

        internal fun parseHex(value: String?, fallback: Int): Int {
            val trimmed = value?.trim().orEmpty()
            if (!trimmed.startsWith("#")) return fallback
            return try {
                Color.parseColor(trimmed)
            } catch (_: IllegalArgumentException) {
                fallback
            }
        }
    }
}

data class NativeComposerConfig(
    val visible: Boolean,
    val chatId: String?,
    val text: String?,
    val placeholder: String,
    val mode: String,
    val barTitle: String,
    val barBody: String,
    val canSend: Boolean,
    val canEdit: Boolean,
    val overLimit: Boolean,
    val charCounter: String,
    val emojiOpen: Boolean,
    val attachEnabled: Boolean,
    val theme: NativeComposerTheme?,
)

/**
 * Telegram Android-parity native chat composer bar:
 * - Crisp hairline top divider + themed surface
 * - Optional Reply / Edit / Forward banner with accent stripe, tap-to-jump, and cancel
 * - Capsule EditText growing smoothly 1..5 lines with full CJK IME composition support
 * - Morphing circular Send / Save / Mic button with haptic feedback & long-press menu
 */
class EchoNativeComposerView(context: Context) : LinearLayout(context) {
    var onTextChange: ((String, Int, Int) -> Unit)? = null
    var onSend: ((String) -> Unit)? = null
    var onAction: ((String) -> Unit)? = null
    var onHeightChange: ((Int) -> Unit)? = null

    private var theme = NativeComposerTheme.DEFAULT_DARK
    private var currentChatId: String? = null
    private var mode = "none"
    private var canSend = true
    private var canEdit = true
    private var overLimit = false
    private var emojiOpen = false
    private var showingSendIcon = false
    private var isApplyingExternalUpdate = false
    private var lastReportedHeightPx = -1
    private var bottomInsetPx = 0

    private val dividerView = View(context)
    private val contentColumn = LinearLayout(context)

    // Reply / Edit / Forward banner
    private val bannerRow = LinearLayout(context)
    private val bannerStripe = View(context)
    private val bannerTitle = TextView(context)
    private val bannerBody = TextView(context)
    private val bannerClose = ImageButton(context)

    // Input row
    private val inputRow = LinearLayout(context)
    private val attachButton = ImageButton(context)
    private val pillContainer = LinearLayout(context)
    private val pillBackground = GradientDrawable()
    private val editText = EditText(context)
    private val counterView = TextView(context)
    private val emojiButton = ImageButton(context)
    private val actionButton = ImageButton(context)
    private val actionCircle = GradientDrawable()

    init {
        orientation = VERTICAL
        elevation = dp(4).toFloat()
        setupHierarchy()
        applyTheme(NativeComposerTheme.DEFAULT_DARK)
        updateActionButton(animated = false)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        val h = if (isVisible) height else 0
        if (h != lastReportedHeightPx) {
            lastReportedHeightPx = h
            onHeightChange?.invoke(h)
        }
    }

    fun setBottomNavigationInset(insetPx: Int) {
        val clamped = insetPx.coerceAtLeast(0)
        if (bottomInsetPx == clamped) return
        bottomInsetPx = clamped
        contentColumn.setPadding(dp(8), dp(6), dp(8), dp(8) + clamped)
    }

    fun applyConfig(config: NativeComposerConfig) {
        config.theme?.let { applyTheme(it) }
        val chatChanged = config.chatId != null && config.chatId != currentChatId
        if (config.chatId != null) {
            currentChatId = config.chatId
        }
        mode = config.mode
        canSend = config.canSend
        canEdit = config.canEdit
        overLimit = config.overLimit
        emojiOpen = config.emojiOpen
        editText.hint = config.placeholder.ifEmpty { "消息" }

        if (config.text != null) {
            val currentText = editText.text?.toString().orEmpty()
            if (chatChanged || currentText != config.text) {
                setText(config.text, null, null)
            }
        }

        val showBanner = config.mode != "none" && (config.barTitle.isNotEmpty() || config.barBody.isNotEmpty())
        if (bannerRow.isVisible != showBanner) {
            TransitionManager.beginDelayedTransition(
                contentColumn,
                AutoTransition().setDuration(150L),
            )
            bannerRow.isVisible = showBanner
        }
        bannerTitle.text = config.barTitle
        bannerBody.text = config.barBody

        attachButton.isVisible = config.attachEnabled && config.mode != "edit"

        counterView.isVisible = config.charCounter.isNotEmpty()
        counterView.text = config.charCounter
        counterView.setTextColor(if (config.overLimit) theme.danger else theme.secondaryText)

        emojiButton.setImageResource(if (emojiOpen) R.drawable.ic_echo_keyboard else R.drawable.ic_echo_emoji)
        emojiButton.imageTintList = ColorStateList.valueOf(if (emojiOpen) theme.accent else theme.secondaryText)

        updateActionButton(animated = true)
    }

    fun setText(newText: String, selectionStart: Int?, selectionEnd: Int?) {
        val current = editText.text?.toString().orEmpty()
        if (current == newText && selectionStart == null && selectionEnd == null) {
            updateActionButton(animated = true)
            return
        }
        isApplyingExternalUpdate = true
        if (current != newText) {
            editText.setText(newText)
        }
        val len = editText.text?.length ?: 0
        val start = (selectionStart ?: len).coerceIn(0, len)
        val end = (selectionEnd ?: start).coerceIn(start, len)
        editText.setSelection(start, end)
        isApplyingExternalUpdate = false
        updateActionButton(animated = true)
    }

    fun focusInput() {
        editText.requestFocus()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
    }

    fun blurInput() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(editText.windowToken, 0)
        editText.clearFocus()
    }

    private fun setupHierarchy() {
        addView(dividerView, LayoutParams(LayoutParams.MATCH_PARENT, dp(1).coerceAtLeast(1)))

        contentColumn.orientation = VERTICAL
        contentColumn.setPadding(dp(8), dp(6), dp(8), dp(8))
        addView(contentColumn, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        setupBanner()
        setupInputRow()
        contentColumn.addView(bannerRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        contentColumn.addView(inputRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
    }

    private fun setupBanner() {
        bannerRow.orientation = HORIZONTAL
        bannerRow.gravity = Gravity.CENTER_VERTICAL
        bannerRow.isVisible = false
        bannerRow.setPadding(dp(4), dp(2), 0, dp(6))

        bannerStripe.background = GradientDrawable().apply {
            cornerRadius = dp(2).toFloat()
        }
        bannerRow.addView(bannerStripe, LayoutParams(dp(3), dp(34)).apply { marginEnd = dp(8) })

        val textColumn = LinearLayout(context).apply {
            orientation = VERTICAL
            setOnClickListener { onAction?.invoke("barTap") }
        }
        bannerTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
        bannerTitle.setTypeface(Typeface.DEFAULT_BOLD)
        bannerTitle.maxLines = 1
        bannerTitle.ellipsize = TextUtils.TruncateAt.END

        bannerBody.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
        bannerBody.maxLines = 1
        bannerBody.ellipsize = TextUtils.TruncateAt.END

        textColumn.addView(bannerTitle)
        textColumn.addView(bannerBody)
        bannerRow.addView(textColumn, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        configureIconButton(bannerClose, R.drawable.ic_echo_close, "取消")
        bannerClose.setOnClickListener {
            performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            onAction?.invoke("barCancel")
        }
        bannerRow.addView(bannerClose, LayoutParams(dp(36), dp(36)))
    }

    private fun setupInputRow() {
        inputRow.orientation = HORIZONTAL
        inputRow.gravity = Gravity.BOTTOM

        configureIconButton(attachButton, R.drawable.ic_echo_attach, "附件")
        attachButton.setOnClickListener {
            performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            blurInput()
            onAction?.invoke("attach")
        }
        inputRow.addView(attachButton, LayoutParams(dp(40), dp(40)).apply { marginEnd = dp(6) })

        pillBackground.cornerRadius = dp(20).toFloat()
        pillContainer.orientation = HORIZONTAL
        pillContainer.gravity = Gravity.BOTTOM
        pillContainer.background = pillBackground
        pillContainer.setPadding(dp(12), dp(2), dp(2), dp(2))

        editText.background = null
        editText.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
        editText.minLines = 1
        editText.maxLines = 5
        editText.isVerticalScrollBarEnabled = true
        editText.gravity = Gravity.CENTER_VERTICAL or Gravity.START
        editText.setPadding(0, dp(8), dp(4), dp(8))
        editText.inputType = InputType.TYPE_CLASS_TEXT or
            InputType.TYPE_TEXT_FLAG_MULTI_LINE or
            InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        editText.contentDescription = "消息输入框"
        editText.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable?) {
                updateActionButton(animated = true)
                if (isApplyingExternalUpdate) return
                val text = s?.toString().orEmpty()
                val selStart = editText.selectionStart.coerceAtLeast(0)
                val selEnd = editText.selectionEnd.coerceAtLeast(selStart)
                onTextChange?.invoke(text, selStart, selEnd)
            }
        })
        pillContainer.addView(editText, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        counterView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
        counterView.isVisible = false
        counterView.setPadding(dp(2), 0, dp(2), dp(11))
        pillContainer.addView(counterView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))

        configureIconButton(emojiButton, R.drawable.ic_echo_emoji, "表情")
        emojiButton.setOnClickListener {
            performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            if (emojiOpen) {
                onAction?.invoke("toggleEmoji")
                focusInput()
            } else {
                blurInput()
                onAction?.invoke("toggleEmoji")
            }
        }
        pillContainer.addView(emojiButton, LayoutParams(dp(38), dp(38)))

        inputRow.addView(pillContainer, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        actionCircle.shape = GradientDrawable.OVAL
        actionButton.scaleType = ImageView.ScaleType.CENTER_INSIDE
        actionButton.setPadding(dp(8), dp(8), dp(8), dp(8))
        actionButton.setOnClickListener {
            performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            if (hasPayload()) {
                onSend?.invoke(editText.text?.toString().orEmpty())
            } else {
                blurInput()
                onAction?.invoke("voice")
            }
        }
        actionButton.setOnLongClickListener {
            if (!hasPayload() || mode == "edit" || !canSend || overLimit) return@setOnLongClickListener false
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            onAction?.invoke("sendMenu")
            true
        }
        inputRow.addView(actionButton, LayoutParams(dp(40), dp(40)).apply { marginStart = dp(6) })
    }

    private fun configureIconButton(button: ImageButton, resId: Int, desc: String) {
        val outValue = TypedValue()
        context.theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, outValue, true)
        button.setBackgroundResource(outValue.resourceId)
        button.setImageResource(resId)
        button.scaleType = ImageView.ScaleType.CENTER_INSIDE
        button.setPadding(dp(8), dp(8), dp(8), dp(8))
        button.contentDescription = desc
    }

    private fun applyTheme(newTheme: NativeComposerTheme) {
        if (theme == newTheme) return
        theme = newTheme
        setBackgroundColor(newTheme.surface)
        dividerView.setBackgroundColor(newTheme.divider)
        (bannerStripe.background as? GradientDrawable)?.setColor(newTheme.accent)
        bannerTitle.setTextColor(newTheme.accent)
        bannerBody.setTextColor(newTheme.secondaryText)
        bannerClose.imageTintList = ColorStateList.valueOf(newTheme.secondaryText)
        attachButton.imageTintList = ColorStateList.valueOf(newTheme.secondaryText)
        pillBackground.setColor(newTheme.fieldBg)
        pillBackground.setStroke(dp(1), newTheme.divider)
        editText.setTextColor(newTheme.text)
        editText.setHintTextColor(newTheme.secondaryText)
        emojiButton.imageTintList = ColorStateList.valueOf(if (emojiOpen) newTheme.accent else newTheme.secondaryText)
        counterView.setTextColor(if (overLimit) newTheme.danger else newTheme.secondaryText)
        updateActionButton(animated = false)
    }

    private fun hasPayload(): Boolean {
        val trimmed = editText.text?.toString()?.trim().orEmpty()
        return trimmed.isNotEmpty() || mode == "forward" || mode == "edit"
    }

    private fun updateActionButton(animated: Boolean) {
        val shouldShowSend = hasPayload()
        val effectiveEnabled = if (mode == "edit") canEdit else canSend
        val iconRes = when {
            shouldShowSend && mode == "edit" -> R.drawable.ic_echo_check
            shouldShowSend -> R.drawable.ic_echo_send
            else -> R.drawable.ic_echo_mic
        }
        actionButton.contentDescription = when {
            shouldShowSend && mode == "edit" -> "保存"
            shouldShowSend -> "发送"
            else -> "语音消息"
        }
        actionButton.isEnabled = if (shouldShowSend) effectiveEnabled && !overLimit else canSend
        actionButton.alpha = if (actionButton.isEnabled) 1f else 0.45f

        val applyStyle = {
            actionButton.setImageResource(iconRes)
            if (shouldShowSend) {
                actionCircle.setColor(theme.accent)
                actionButton.background = actionCircle
                actionButton.imageTintList = ColorStateList.valueOf(Color.WHITE)
            } else {
                val outValue = TypedValue()
                context.theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, outValue, true)
                actionButton.setBackgroundResource(outValue.resourceId)
                actionButton.imageTintList = ColorStateList.valueOf(theme.secondaryText)
            }
        }

        if (animated && shouldShowSend != showingSendIcon) {
            showingSendIcon = shouldShowSend
            actionButton.animate()
                .scaleX(0.72f)
                .scaleY(0.72f)
                .setDuration(110)
                .withEndAction {
                    applyStyle()
                    actionButton.animate().scaleX(1f).scaleY(1f).setDuration(160).start()
                }
                .start()
        } else {
            showingSendIcon = shouldShowSend
            applyStyle()
        }
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()
}
