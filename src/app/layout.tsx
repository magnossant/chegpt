import type { Metadata } from 'next';
import './globals.css';
export const metadata: Metadata = { title:'CHEGPT — chat con cariño', description:'Esta IA no te roba el trabajo, solo te roba el corazón.' };
export default function RootLayout({children}:{children:React.ReactNode}) { return <html lang="es"><body>{children}</body></html>; }
