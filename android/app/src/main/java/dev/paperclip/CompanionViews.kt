package dev.paperclip

import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.google.android.material.R as MaterialR
import com.google.android.material.button.MaterialButton
import com.google.android.material.color.MaterialColors
import com.google.android.material.materialswitch.MaterialSwitch
import com.google.android.material.shape.MaterialShapeDrawable
import com.google.android.material.shape.ShapeAppearanceModel
import com.google.android.material.textview.MaterialTextView
import androidx.core.graphics.ColorUtils
import androidx.core.graphics.PathParser

internal class CompanionViews(private val activity: MainActivity) {
    val dark = activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
        Configuration.UI_MODE_NIGHT_YES

    val canvas = color(MaterialR.attr.colorSurface)
    val nav = color(MaterialR.attr.colorSurfaceContainer)
    val ink = color(MaterialR.attr.colorOnSurface)
    val muted = color(MaterialR.attr.colorOnSurfaceVariant)
    val divider = color(MaterialR.attr.colorOutlineVariant)
    val accent = color(androidx.appcompat.R.attr.colorPrimary)
    val tint = color(MaterialR.attr.colorSecondaryContainer)
    val lift = color(MaterialR.attr.colorSurfaceContainerLow)
    val danger = color(androidx.appcompat.R.attr.colorError)
    private val onTint = color(MaterialR.attr.colorOnSecondaryContainer)
    private val press = ColorUtils.setAlphaComponent(ink, 27)

    private fun color(attribute: Int): Int = MaterialColors.getColor(activity, attribute, Color.TRANSPARENT)

    private fun appearance(attribute: Int): Int = TypedValue().let { value ->
        activity.theme.resolveAttribute(attribute, value, true)
        value.resourceId
    }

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
        background = shape(lift, 28)
    }

    fun panel(gap: Int = 0, padding: Int = 16): LinearLayout = column(gap).apply {
        setPaddingRelative(dp(padding), dp(padding), dp(padding), dp(padding))
        background = shape(nav, 22)
    }

    fun text(content: CharSequence, size: Float = 15f, color: Int = ink, weight: Boolean = false): TextView =
        MaterialTextView(activity).apply {
            setTextAppearance(appearance(
                if (weight) MaterialR.attr.textAppearanceTitleSmall else MaterialR.attr.textAppearanceBodyMedium,
            ))
            text = content
            textSize = size
            setTextColor(color)
            includeFontPadding = false
        }

    fun title(content: String): TextView = text(content, 28f).apply {
        setTextAppearance(appearance(MaterialR.attr.textAppearanceHeadlineSmall))
        setTextColor(ink)
        isAccessibilityHeading = true
    }

    fun section(content: String): TextView = text(content, 14f, muted, true).apply {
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
    ): MaterialButton = MaterialButton(activity, null,
        if (filled) MaterialR.attr.materialButtonStyle else androidx.appcompat.R.attr.borderlessButtonStyle,
    ).apply {
        text = content
        isEnabled = enabled
        minHeight = dp(if (filled) 52 else 48)
        minimumHeight = minHeight
        if (icon != null) {
            this.icon = glyph(icon)
            iconSize = dp(20)
            iconGravity = MaterialButton.ICON_GRAVITY_TEXT_START
        }
        setOnClickListener { click() }
    }

    fun iconButton(glyph: CompanionIcon, description: String, emphasized: Boolean = false, click: () -> Unit): MaterialButton =
        MaterialButton(activity, null,
            if (emphasized) MaterialR.attr.materialButtonStyle else androidx.appcompat.R.attr.borderlessButtonStyle,
        ).apply {
            contentDescription = description
            icon = this@CompanionViews.glyph(glyph)
            iconSize = dp(22)
            iconPadding = 0
            iconGravity = MaterialButton.ICON_GRAVITY_TEXT_START
            insetTop = 0
            insetBottom = 0
            setPadding(0, 0, 0, 0)
            layoutParams = LinearLayout.LayoutParams(dp(48), dp(48))
            minWidth = 0
            minHeight = 0
            setOnClickListener { click() }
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
        glyph?.let {
            addView(row().apply {
                gravity = Gravity.CENTER
                background = shape(tint, 12)
                addView(icon(it, if (destructive) danger else onTint), LinearLayout.LayoutParams(dp(20), dp(20)))
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            }, LinearLayout.LayoutParams(dp(38), dp(38)))
        }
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
        val switch = MaterialSwitch(activity).apply {
            contentDescription = listOfNotNull(title, detail).joinToString(". ")
            minHeight = dp(48)
            isChecked = checked
            setOnCheckedChangeListener { _, value -> change(value) }
        }
        background = ripple(Color.TRANSPARENT, 14, press)
        setOnClickListener { switch.isChecked = !switch.isChecked }
        isFocusable = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(switch)
    }

    fun badge(glyph: CompanionIcon): LinearLayout = row().apply {
        gravity = Gravity.CENTER
        background = shape(tint, 19)
        addView(icon(glyph, onTint), LinearLayout.LayoutParams(dp(30), dp(30)))
        layoutParams = LinearLayout.LayoutParams(dp(59), dp(59))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    }

    fun icon(glyph: CompanionIcon, color: Int = ink): ImageView = ImageView(activity).apply {
        setImageDrawable(this@CompanionViews.glyph(glyph, color))
        scaleType = ImageView.ScaleType.FIT_CENTER
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun weightedRow(vararg children: View): LinearLayout = row(5).apply {
        children.forEach { addView(it, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)) }
    }

    fun glyph(icon: CompanionIcon, color: Int = ink): Drawable = StrokeIcon(icon, color)

    fun shape(fill: Int, radius: Int): MaterialShapeDrawable =
        MaterialShapeDrawable(ShapeAppearanceModel.builder().setAllCornerSizes(dp(radius).toFloat()).build()).apply {
            fillColor = ColorStateList.valueOf(fill)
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
    CAMERA("M5 7h3l2-3h4l2 3h3a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2z M16 13a4 4 0 1 1-8 0 4 4 0 0 1 8 0z"),
    BATTERY("M4.5 7.5h13a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2z M22 10v4 M5 12h9"),
    BATTERY_CHARGING("M4.5 7.5h13a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2z M22 10v4 m-11-5-2 3h4l-2 3"),
    PLAY("M9 5v14l11-7z"),
    PAUSE("M9 5v14 M15 5v14"),
    PREVIOUS("M7 6v12 M18 6 9 12l9 6z"),
    NEXT("M17 6v12 M6 6l9 6-9 6z"),
    BLUETOOTH("M6 17 17 6l-5-4v20l5-4L6 7"),
    MUSIC("M10 18V6l10-2v12 M10 18a3 2 0 1 1-6 0a3 2 0 1 1 6 0 M20 16a3 2 0 1 1-6 0a3 2 0 1 1 6 0"),
    NOTE("M6 4h8l4 4v12H6z M14 4v5h4 M9 13h6 M9 16h4"),
}

private class StrokeIcon(icon: CompanionIcon, private val baseColor: Int) : Drawable() {
    private var tint: ColorStateList? = null
    private val path = PathParser.createPathFromPathData(icon.path)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = baseColor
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

    override fun isStateful(): Boolean = tint?.isStateful == true

    override fun setTintList(tint: ColorStateList?) {
        this.tint = tint
        onStateChange(state)
    }

    override fun onStateChange(state: IntArray): Boolean {
        val color = tint?.getColorForState(state, baseColor) ?: baseColor
        if (paint.color == color) return false
        paint.color = color
        invalidateSelf()
        return true
    }

    override fun setAlpha(alpha: Int) { paint.alpha = alpha }
    override fun setColorFilter(filter: ColorFilter?) { paint.colorFilter = filter }

    @Deprecated("Required by Drawable")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}
