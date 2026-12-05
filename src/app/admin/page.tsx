import { redirect } from 'next/navigation';
import { createClient } from '@/lib/supabase/server';
import { ChatApp } from '@/components/chat-app';
export default async function AdminPage(){const supabase=await createClient();const {data:{user}}=await supabase.auth.getUser();if(!user)redirect('/login');const {data:p}=await supabase.from('profiles').select('role').eq('id',user.id).single();if(p?.role!=='admin')redirect('/chat');return <ChatApp role="admin" showTerms={false}/>;}
