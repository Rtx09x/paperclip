package dev.paperclip

import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import androidx.appcompat.app.AlertDialog
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.textfield.TextInputEditText
import com.google.android.material.textfield.TextInputLayout

internal fun MainActivity.confirmAction(
    title: String,
    description: String,
    actionTitle: String,
    destructive: Boolean = false,
    onConfirm: () -> Unit,
) {
    val dialog = MaterialAlertDialogBuilder(this)
        .setTitle(title)
        .setMessage(description)
        .setNegativeButton("Cancel", null)
        .setPositiveButton(actionTitle) { _, _ -> onConfirm() }
        .show()
    if (destructive) dialog.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(ui.danger)
}

internal fun MainActivity.chooseAction(
    title: String,
    actions: List<Pair<String, () -> Unit>>,
) {
    MaterialAlertDialogBuilder(this)
        .setTitle(title)
        .setItems(actions.map { it.first }.toTypedArray()) { _, index -> actions[index].second() }
        .setNegativeButton("Cancel", null)
        .show()
}

internal fun MainActivity.chooseOne(
    title: String,
    choices: List<String>,
    selected: Int,
    onChoose: (Int) -> Unit,
) {
    MaterialAlertDialogBuilder(this)
        .setTitle(title)
        .setSingleChoiceItems(choices.toTypedArray(), selected) { dialog, index ->
            dialog.dismiss()
            onChoose(index)
        }
        .setNegativeButton("Cancel", null)
        .show()
}

internal fun MainActivity.promptForText(
    title: String,
    description: String,
    hint: String,
    submit: String,
    inputMode: Int,
    privateInput: Boolean = false,
    validation: (String) -> String?,
) {
    val builder = MaterialAlertDialogBuilder(this)
    val themedContext = builder.context
    val field = TextInputEditText(themedContext).apply {
        setSingleLine()
        inputType = inputMode
        imeOptions = EditorInfo.IME_ACTION_DONE
        if (privateInput) {
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            isSaveEnabled = false
        }
    }
    val inputLabel = hint
    val input = TextInputLayout(themedContext).apply {
        setPaddingRelative(ui.dp(24), ui.dp(9), ui.dp(24), 0)
        this.hint = inputLabel
        addView(field)
    }
    val dialog = builder.setTitle(title)
        .setMessage(description)
        .setView(input)
        .setNegativeButton("Cancel", null)
        .setPositiveButton(submit, null)
        .create()
    val send = {
        val failure = validation(field.text.toString().trim())
        if (failure == null) dialog.dismiss() else input.error = failure
    }
    field.setOnEditorActionListener { _, action, _ ->
        if (action == EditorInfo.IME_ACTION_DONE) {
            send()
            true
        } else false
    }
    dialog.setOnShowListener {
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener { send() }
    }
    field.requestFocus()
    dialog.window?.setSoftInputMode(
        WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
            WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE,
    )
    dialog.show()
}
