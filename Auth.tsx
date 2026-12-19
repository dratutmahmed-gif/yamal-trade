import { useState } from "react";
import type { FormEvent } from "react";
import { supabase } from "../lib/supabase";

export default function Auth({ onDone }: { onDone: () => void }) {
  const [mode, setMode] = useState<"login" | "signup" | "reset">("login");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setBusy(true); setMessage("");
    try {
      if (mode === "signup") {
        const { error } = await supabase.auth.signUp({
          email, password, options: { data: { display_name: name.trim() || email.split("@")[0] } }
        });
        if (error) throw error;
        setMessage("Проверь почту: отправлено письмо для подтверждения регистрации.");
      } else if (mode === "reset") {
        const { error } = await supabase.auth.resetPasswordForEmail(email, {
          redirectTo: `${location.origin}/`
        });
        if (error) throw error;
        setMessage("Если адрес зарегистрирован, письмо для восстановления отправлено.");
      } else {
        const { error } = await supabase.auth.signInWithPassword({ email, password });
        if (error) throw error;
        onDone();
      }
    } catch (err) { setMessage(err instanceof Error ? err.message : "Не удалось выполнить запрос."); }
    finally { setBusy(false); }
  }

  return <main className="auth-wrap"><div className="auth-card">
    <div className="brand large">TRADE<span>+</span></div><div className="eyebrow">EDUCATIONAL TERMINAL</div>
    <h1>{mode === "login" ? "С возвращением" : mode === "signup" ? "Создать аккаунт" : "Восстановление пароля"}</h1>
    <p className="muted">Учебная торговля. Все средства виртуальные.</p>
    <form onSubmit={submit} className="auth-form">
      {mode === "signup" && <label>Отображаемое имя<input value={name} onChange={e => setName(e.target.value)} maxLength={40} placeholder="Ваше имя"/></label>}
      <label>Email<input type="email" required autoComplete="email" value={email} onChange={e => setEmail(e.target.value)} placeholder="name@example.com"/></label>
      {mode !== "reset" && <label>Пароль<input type="password" required minLength={8} autoComplete={mode === "login" ? "current-password" : "new-password"} value={password} onChange={e => setPassword(e.target.value)} placeholder="Минимум 8 символов"/></label>}
      <button className="primary full" disabled={busy}>{busy ? "Подождите…" : mode === "login" ? "Войти" : mode === "signup" ? "Зарегистрироваться" : "Отправить ссылку"}</button>
    </form>
    {message && <div className="notice">{message}</div>}
    <div className="auth-links">
      <button onClick={() => setMode(mode === "login" ? "signup" : "login")}>{mode === "login" ? "Создать аккаунт" : "У меня уже есть аккаунт"}</button>
      {mode === "login" && <button onClick={() => setMode("reset")}>Забыли пароль?</button>}
    </div>
  </div></main>;
}
