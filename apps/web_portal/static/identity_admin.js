(() => {
    "use strict";

    const root = document.getElementById("identity-admin-root");
    if (!root || typeof HTMLDialogElement === "undefined") return;

    // Rejecting or ignoring shares this form and needs no name, so the field is
    // required only while the approve button is the one being pressed.
    root.querySelectorAll('button[value="approve_non_member"]').forEach((approve) => {
        const name = approve.form.elements.namedItem("display_name");
        approve.form.querySelectorAll('button[name="action"]').forEach((button) => {
            button.addEventListener("click", () => {
                name.required = button === approve;
            });
        });
    });

    root.querySelectorAll('form[method="post"]').forEach((form, index) => {
        const submit = form.querySelector('button[type="submit"], button:not([type])');
        if (!submit) return;
        const label =
            form.dataset.dialogLabel || submit.textContent.trim() || "開啟操作";
        const dialog = document.createElement("dialog");
        dialog.className = "portal-action-dialog";
        dialog.setAttribute("aria-labelledby", `identity-dialog-title-${index}`);

        const heading = document.createElement("h3");
        heading.id = `identity-dialog-title-${index}`;
        heading.textContent = label;
        const cancel = document.createElement("button");
        cancel.type = "button";
        cancel.className = "portal-button portal-button-secondary";
        cancel.textContent = "取消";
        cancel.addEventListener("click", () => dialog.close());

        const trigger = document.createElement("button");
        trigger.type = "button";
        trigger.className = "portal-button portal-button-secondary portal-dialog-trigger";
        trigger.textContent = label;
        trigger.disabled = submit.disabled;
        trigger.addEventListener("click", () => dialog.showModal());

        form.before(trigger);
        form.replaceWith(dialog);
        dialog.append(heading, form, cancel);
    });
})();
