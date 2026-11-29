package dev.paperclip

import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ImageSpan
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.core.graphics.PathParser

internal class CompanionViews(private val activity: MainActivity) {
    val dark = activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
        Configuration.UI_MODE_NIGHT_YES

    val canvas = activity.getColor(R.color.companion_canvas)
    val nav = ColorUtils.blendARGB(canvas, activity.getColor(R.color.companion_nav), .72f)
    val ink = activity.getColor(R.color.companion_ink)
    val muted = activity.getColor(R.color.companion_muted)
    val divider = activity.getColor(R.color.companion_divider)
    val accent = activity.getColor(R.color.companion_accent)
    val onAccent = activity.getColor(R.color.companion_on_accent)
    val tint = activity.getColor(R.color.companion_tint)
    val lift = ColorUtils.blendARGB(canvas, tint, if (dark) .64f else .55f)
    val danger = Color.parseColor(if (dark) "#F2B8B5" else "#A3312E")
    private val press = ColorUtils.setAlphaComponent(ink, 27)

    fun column(gap: Int = 0): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        if (gap > 0) {
            dividerDrawable = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setSize(dp(gap), dp(gap))
            }
            showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
        }
    }

    fun row(gap: Int = 0): LinearLayout = column(gap).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
    }

    fun hero(gap: Int = 12): LinearLayout = column(gap).apply {
        setPaddingRelative(dp(22), dp(22), dp(22), dp(22))
        background = shape(lift, 27)
    }

    fun text(content: CharSequence, size: Float = 15f, color: Int = ink, weight: Boolean = false): TextView =
        TextView(activity).apply {
            text = content
            textSize = size
            setTextColor(color)
            typeface = Typeface.create(if (weight) "sans-serif-medium" else "sans-serif", Typeface.NORMAL)
            includeFontPadding = false
        }

    fun title(content: String): TextView = text(content, 30f).apply {
        typeface = Typeface.create("sans-serif", Typeface.NORMAL)
        letterSpacing = -0.025f
        isAccessibilityHeading = true
    }

    fun section(content: String): TextView = text(content, 14f, accent, true).apply {
        isAccessibilityHeading = true
        setPaddingRelative(0, dp(8), 0, dp(6))
    }

    fun label(content: String): TextView = text(content, 16f, ink, true)

    fun note(content: CharSequence): TextView = text(content, 14f, muted).apply {
        setLineSpacing(dp(3).toFloat(), 1f)
    }

    fun line(): View = View(activity).apply {
        setBackgroundColor(divider)
        layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(1))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun space(height: Int): View = View(activity).apply {
        layoutParams = LinearLayout.LayoutParams(1, dp(height))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun action(
        content: String,
        filled: Boolean = false,
        enabled: Boolean = true,
        icon: CompanionIcon? = null,
        click: () -> Unit,
    ): Button = Button(activity).apply {
        text = content
        gravity = Gravity.CENTER
        textSize = if (filled) 15f else 14f
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        isAllCaps = false
        letterSpacing = 0f
        isEnabled = enabled
        minHeight = dp(if (filled) 52 else 48)
        minimumHeight = minHeight
        minWidth = 0
        minimumWidth = 0
        stateListAnimator = null
        setPaddingRelative(dp(16), dp(8), dp(16), dp(8))
        val foreground = if (filled) onAccent else accent
        setTextColor(foreground)
        if (!enabled) alpha = 0.45f
        if (icon != null) {
            val drawable = StrokeIcon(icon, foreground).apply { setBounds(0, 0, dp(19), dp(19)) }
            val alignment = if (Build.VERSION.SDK_INT >= 29) ImageSpan.ALIGN_CENTER else ImageSpan.ALIGN_BOTTOM
            text = SpannableString("\uFFFC  $content").apply {
                setSpan(ImageSpan(drawable, alignment), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            contentDescription = content
        }
        background = ripple(if (filled) accent else Color.TRANSPARENT, 26, if (filled) 0x30FFFFFF else press)
        setOnClickListener { click() }
    }

    fun navigation(content: String, glyph: CompanionIcon, selected: Boolean, click: () -> Unit): LinearLayout =
        column(4).apply {
            gravity = Gravity.CENTER
            minimumHeight = dp(61)
            setPadding(0, dp(4), 0, dp(4))
            contentDescription = content
            isSelected = selected
            wireClick(this, true, 18, click)
            val iconColor = if (selected) accent else muted
            val indicator = row().apply {
                gravity = Gravity.CENTER
                if (selected) background = shape(tint, 18)
                addView(icon(glyph, iconColor), LinearLayout.LayoutParams(dp(22), dp(22)))
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            }
            addView(indicator, LinearLayout.LayoutParams(dp(52), dp(29)))
            addView(text(content, 12f, iconColor, selected).apply {
                gravity = Gravity.CENTER
                isSingleLine = true
                ellipsize = TextUtils.TruncateAt.END
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            })
        }

    fun iconButton(glyph: CompanionIcon, description: String, click: () -> Unit): LinearLayout =
        row().apply {
            gravity = Gravity.CENTER
            contentDescription = description
            addView(icon(glyph), LinearLayout.LayoutParams(dp(23), dp(23)))
            layoutParams = LinearLayout.LayoutParams(dp(48), dp(48))
            wireClick(this, true, 24, click)
        }

    fun listItem(
        title: String,
        detail: String? = null,
        glyph: CompanionIcon? = null,
        enabled: Boolean = true,
        destructive: Boolean = false,
        click: (() -> Unit)? = null,
    ): LinearLayout = row(14).apply {
        minimumHeight = dp(56)
        setPaddingRelative(dp(3), dp(9), dp(10), dp(9))
        glyph?.let { addView(icon(it, if (destructive) danger else muted), LinearLayout.LayoutParams(dp(23), dp(23))) }
        val copy = column(4).apply {
            addView(text(title, 16f, if (destructive) danger else ink))
            detail?.takeUnless(String::isBlank)?.let { addView(note(it)) }
        }
        addView(copy, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        if (click != null) {
            addView(icon(CompanionIcon.CHEVRON, muted), LinearLayout.LayoutParams(dp(18), dp(18)))
            wireClick(this, enabled, 14, click)
        }
    }

    fun toggle(title: String, checked: Boolean, detail: String? = null, change: (Boolean) -> Unit): LinearLayout = row(12).apply {
        minimumHeight = dp(59)
        setPaddingRelative(dp(3), dp(8), dp(7), dp(8))
        val copy = column(4).apply {
            addView(text(title, 16f))
            detail?.let { addView(note(it)) }
        }
        addView(copy, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        val thumb = ColorStateList(
            arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
            intArrayOf(accent, ColorUtils.blendARGB(canvas, muted, .72f)),
        )
        val track = ColorStateList(
            arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
            intArrayOf(tint, divider),
        )
        val switch = Switch(activity).apply {
            contentDescription = listOfNotNull(title, detail).joinToString(". ")
            thumbTintList = thumb
            trackTintList = track
            minHeight = dp(48)
            isChecked = checked
            setOnCheckedChangeListener { _, value -> change(value) }
        }
        copy.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        background = ripple(Color.TRANSPARENT, 14, press)
        setOnClickListener { switch.isChecked = !switch.isChecked }
        isFocusable = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(switch)
    }

    fun badge(glyph: CompanionIcon): LinearLayout = row().apply {
        gravity = Gravity.CENTER
        background = shape(tint, 19)
        addView(icon(glyph, accent), LinearLayout.LayoutParams(dp(30), dp(30)))
        layoutParams = LinearLayout.LayoutParams(dp(59), dp(59))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    }

    fun icon(glyph: CompanionIcon, color: Int = ink): ImageView = ImageView(activity).apply {
        setImageDrawable(StrokeIcon(glyph, color))
        scaleType = ImageView.ScaleType.FIT_CENTER
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun weightedRow(vararg children: View): LinearLayout = row(5).apply {
        children.forEach { addView(it, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)) }
    }

    fun shape(fill: Int, radius: Int): GradientDrawable = GradientDrawable().apply {
        cornerRadius = dp(radius).toFloat()
        setColor(fill)
    }

    fun dp(value: Int): Int = (value * activity.resources.displayMetrics.density + 0.5f).toInt()

    private fun wireClick(view: View, enabled: Boolean, radius: Int, click: () -> Unit) {
        view.isEnabled = enabled
        view.isFocusable = enabled
        view.background = ripple(Color.TRANSPARENT, radius, press)
        if (enabled) view.setOnClickListener { click() } else view.alpha = .45f
    }

    private fun ripple(fill: Int, radius: Int, overlay: Int) =
        RippleDrawable(ColorStateList.valueOf(overlay), shape(fill, radius), shape(Color.WHITE, radius))
}

internal enum class CompanionIcon(val path: String) {
    MAC("M5 5h14a1 1 0 0 1 1 1v10H4V6a1 1 0 0 1 1-1z M2 19h20 M9 19h6"),
    THEME("M20.7 15.6A9 9 0 0 1 8.4 3.3 8.8 8.8 0 1 0 20.7 15.6z"),
    FILES("M3 8V6a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8z M3 9h18"),
    TRANSFERS("M7 4v15m-4-4 4 4 4-4 M17 20V5m-4 4 4-4 4 4"),
    SETTINGS("M4 6h7m4 0h5 M4 12h3m4 0h9 M4 18h10m4 0h2 M11 4v4 M7 10v4 M14 16v4"),
    CLIPBOARD("M9 5H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-3 M9 3h6v5H9z M8 13h8 M8 17h5"),
    LINK("M10 13.5 14 9.5 M9 16.5l-1 1a3 3 0 0 1-4.3-4.3l3-3a3 3 0 0 1 4.3 0 M15 7.5l1-1a3 3 0 0 1 4.3 4.3l-3 3a3 3 0 0 1-4.3 0"),
    RING("M5 17h14l-1.5-2.5V10a5.5 5.5 0 1 0-11 0v4.5L5 17z M10 20h4 M3.5 8l-1 2 M20.5 8l1 2"),
    WIFI("M3 9a14 14 0 0 1 18 0 M6 12a9.4 9.4 0 0 1 12 0 M9 15a4.7 4.7 0 0 1 6 0 M12 18v.05"),
    PHONE("M7 4h10a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z M11 17h2"),
    BACK("M19 12H5m6-6-6 6 6 6"),
    PLUS("M12 5v14M5 12h14"),
    CLOSE("M6 6l12 12M18 6 6 18"),
    CHEVRON("m9 6 6 6-6 6"),
    QR("M3 9V3h6 M15 3h6v6 M21 15v6h-6 M9 21H3v-6 M7 7h3v3H7z M14 7h3v3h-3z M7 14h3v3H7z M14 14h3v3h-3z"),
    BATTERY("M4 8h15v8H4z M21 10v4 M7 10.5h5"),
    NOTE("M6 4h8l4 4v12H6z M14 4v5h4 M9 13h6 M9 16h4"),
}

private class StrokeIcon(icon: CompanionIcon, color: Int) : Drawable() {
    private val path = PathParser.createPathFromPathData(icon.path)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        this.color = color
        style = Paint.Style.STROKE
        strokeWidth = 1.65f
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }

    override fun draw(canvas: Canvas) {
        val scale = minOf(bounds.width(), bounds.height()) / 24f
        val state = canvas.save()
        canvas.translate(bounds.exactCenterX() - 12 * scale, bounds.exactCenterY() - 12 * scale)
        canvas.scale(scale, scale)
        path?.let { canvas.drawPath(it, paint) }
        canvas.restoreToCount(state)
    }

    override fun setAlpha(alpha: Int) { paint.alpha = alpha }
    override fun setColorFilter(filter: ColorFilter?) { paint.colorFilter = filter }

    @Deprecated("Required by Drawable")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}
