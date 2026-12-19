import { useEffect,useState } from "react";
import { supabase } from "../lib/supabase";
type Note={id:string;title:string;body:string;read_at:string|null;created_at:string};
export default function NotificationsPanel(){
 const [items,setItems]=useState<Note[]>([]);const [error,setError]=useState("");
 async function load(){if(!supabase)return;const {data,error}=await supabase.from("notifications").select("id,title,body,read_at,created_at").order("created_at",{ascending:false}).limit(100);if(error)setError(error.message);else setItems((data||[]) as Note[]);}
 useEffect(()=>{void load()},[]);
 async function mark(id:string){const {error}=await supabase!.from("notifications").update({read_at:new Date().toISOString()}).eq("id",id);if(error)setError(error.message);else await load();}
 return <><div className="page-heading"><div><div className="eyebrow">INBOX</div><h1>Уведомления</h1><p className="muted">Системные сообщения и события аккаунта.</p></div></div>{error&&<div className="notice">{error}</div>}<section className="panel">{items.length?items.map(n=><div className={`notification-row ${n.read_at?"read":""}`} key={n.id}><div><b>{n.title}</b><p>{n.body}</p><small>{new Date(n.created_at).toLocaleString("ru-RU")}</small></div>{!n.read_at&&<button className="text-button" onClick={()=>mark(n.id)}>Прочитано</button>}</div>):<div className="empty-state">Уведомлений пока нет</div>}</section></>;
}
