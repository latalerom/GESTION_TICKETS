const resetForm = document.querySelector("#reset-password-form");
const resetStatus = document.querySelector("#reset-status");
const params = new URLSearchParams(window.location.search);
const token = (params.get("token") || "").trim();

async function initResetPage() {
    if (!token) {
        resetStatus.textContent = "El enlace de recuperacion es invalido o falta el token.";
        ui.toast("Enlace de recuperacion invalido.", "error");
        return;
    }

    try {
        await api.validatePasswordResetToken(token);
        resetStatus.textContent = "Ingresa y confirma tu nueva contrasena.";
        resetForm.classList.remove("hidden");
    } catch (error) {
        resetStatus.textContent = error.message || "El enlace de recuperacion es invalido o ha expirado.";
        ui.toast(resetStatus.textContent, "error");
    }
}

resetForm?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const password = document.querySelector("#new-password").value;
    const confirmPassword = document.querySelector("#confirm-password").value;

    if (password !== confirmPassword) {
        ui.toast("Las contrasenas no coinciden.", "error");
        return;
    }

    const submitBtn = resetForm.querySelector('button[type="submit"]');
    try {
        submitBtn.disabled = true;
        const result = await api.confirmPasswordReset(token, password, confirmPassword);
        resetForm.classList.add("hidden");
        resetStatus.textContent = result.message;
        ui.toast(result.message, "success");
    } catch (error) {
        submitBtn.disabled = false;
        ui.toast(error.message, "error");
    }
});

initResetPage();
