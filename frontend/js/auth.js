const form = document.querySelector("#login-form");
const forgotPasswordButton = document.querySelector("#forgot-password-button");

function showMessage(text, type = "error") {
    ui.toast(text, type);
}

form.addEventListener("submit", async (event) => {
    event.preventDefault();

    const formData = new FormData(form);

    try {
        await api.login(formData.get("email"), formData.get("password"));
        window.location.href = "dashboard.html";
    } catch (error) {
        showMessage(error.message);
    }
});

forgotPasswordButton?.addEventListener("click", () => {
    const overlay = document.createElement("div");
    overlay.className = "dialog-overlay";
    overlay.innerHTML = `
        <section class="dialog" role="dialog" aria-modal="true" aria-labelledby="forgot-title">
            <h2 id="forgot-title">Recuperar contrasena</h2>
            <p class="muted">Ingresa tu correo registrado. Si la cuenta esta activa, te enviaremos un enlace valido por 30 minutos.</p>
            <form id="forgot-password-form">
                <label for="forgot-email">Correo electronico</label>
                <input id="forgot-email" name="email" type="email" autocomplete="email" required>
                <div class="dialog-actions" style="margin-top:14px;">
                    <button class="button secondary" type="button" data-dialog="cancel">Cancelar</button>
                    <button class="button primary" type="submit">Enviar enlace</button>
                </div>
            </form>
        </section>
    `;

    const close = () => {
        overlay.classList.add("dialog-leaving");
        window.setTimeout(() => overlay.remove(), 160);
    };

    overlay.querySelector('[data-dialog="cancel"]').addEventListener("click", close);
    overlay.addEventListener("click", (event) => {
        if (event.target === overlay) {
            close();
        }
    });

    const forgotForm = overlay.querySelector("#forgot-password-form");
    forgotForm.addEventListener("submit", async (event) => {
        event.preventDefault();
        const submitBtn = forgotForm.querySelector('button[type="submit"]');
        const email = forgotForm.querySelector("#forgot-email").value.trim();

        try {
            submitBtn.disabled = true;
            const res = await api.requestPasswordReset(email);
            close();
            showMessage(res.message, "success");
        } catch (error) {
            submitBtn.disabled = false;
            showMessage(error.message, "error");
        }
    });

    document.body.appendChild(overlay);
    overlay.querySelector("#forgot-email").focus();
});
