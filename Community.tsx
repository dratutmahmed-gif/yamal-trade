import { useEffect, useState } from "react";
import type { FormEvent } from "react";
import { Send } from "lucide-react";
import { supabase } from "../lib/supabase";

type ChatMessage={id:number;user_id:string;body:string;created_at:string;profiles?:{display_name:string;rank:string;prefix:string}|null};
export default function Community() {
 const [items,setItems]=useState<ChatMessage[]>([]);
 const [body,setBody]=useState("");const [busy,setBusy]=useState(false);const [error,setError]=useState("");const [loading,setLoading]=useState(true);
 async function load(){
  if(!supabase)return;
  const {data,error}=await supabase.from("chat_messages").select("id,user_id,body,created_at").order("created_at",{ascending:false}).limit(80);
  if(error){setError(error.message);setLoading(false);return;}
  setError("");
  const rows=(data||[]).reverse();
  const ids=[...new Set(rows.map(r=>r.user_id))];
  const {data:profiles}=ids.length?await supabase.rpc("get_chat_profiles",{p_ids:ids}):{data:[] as any[]};
  const map=new Map((profiles||[]).map(p=>[p.id,p]));
  setItems(rows.map(r=>({...r,profiles:map.get(r.user_id)||null})) as ChatMessage[]);
  setLoading(false);
 }
 useEffect(()=>{load();if(!supabase)return;const channel=supabase.channel("trade-plus-chat").on("postgres_changes",{event:"INSERT",schema:"public",table:"chat_messages"},()=>load()).subscribe();return()=>{supabase?.removeChannel(channel)};},[]);
 async function send(e:FormEvent){e.preventDefault();if(!supabase||!body.trim()||busy)return;setBusy(true);setError("");try{const {error}=await supabase.rpc("send_chat_message",{p_body:body.trim()});if(error)setError(error.message);else{setBody("");await load();}}catch{setError("Не удалось отправить сообщение. Проверь подключение.");}finally{setBusy(false);}}
 return <><div className="page-heading"><div><div className="eyebrow">COMMUNITY</div><h1>Общий чат</h1><p className="muted">Общение участников учебной платформы.</p></div><span className="pill demo-pill">REALTIME</span></div>
 <section className="panel chat-panel"><div className="chat-messages">{loading?<div className="empty-state">Загружаем сообщения…</div>:items.length?items.map(m=><div className="chat-message" key={m.id}><div className="chat-avatar">{(m.profiles?.display_name||"T").slice(0,1).toUpperCase()}</div><div className="chat-copy"><div className="chat-meta"><b>{m.profiles?.prefix?`${m.profiles.prefix} `:""}{m.profiles?.display_name||"Участник"}</b><span>{m.profiles?.rank||"Новичок"}</span><time>{new Date(m.created_at).toLocaleTimeString("ru-RU",{hour:"2-digit",minute:"2-digit"})}</time></div><p>{m.body}</p></div></div>):<div className="empty-state">Сообщений пока нет</div>}</div>
 <form className="chat-compose" onSubmit={send}><input value={body} maxLength={500} onChange={e=>setBody(e.target.value)} placeholder="Написать сообщение…"/><button className="primary" disabled={busy||!body.trim()}><Send size={16}/></button></form>{error&&<div className="notice">{error}</div>}</section></>;
}
