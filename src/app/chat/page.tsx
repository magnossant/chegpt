import { redirect } from 'next/navigation';
import { createClient } from '@/lib/supabase/server';
import { ChatApp } from '@/components/chat-app';
export default async function ChatPage(){const supabase=await createClient();const {data:{user}}=await supabase.auth.getUser();if(!user)redirect('/login');const {data:p}=await supabase.from('profiles').select('role').eq('id',user.id).single();if(p?.role!=='user')redirect('/');const {data:accepted}=await supabase.from('terms_acceptances').select('id').eq('user_id',user.id).maybeSingle();return <ChatApp role="user" showTerms={!accepted}/>;}
