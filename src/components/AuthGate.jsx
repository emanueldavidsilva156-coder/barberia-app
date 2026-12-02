import { useCallback, useEffect, useState } from 'react';
import App from '../App.jsx';
import AuthScreen from './AuthScreen.jsx';
import { authService, store } from '../services/store.js';

export default function AuthGate() {
  const [status, setStatus] = useState('checking');
  const [error, setError] = useState('');
  const [profile, setProfile] = useState(null);
  const [notice] = useState(() => (store.consumeForcedLogoutNotice()
    ? 'La administración actualizó la app. Volvé a ingresar con tu usuario y contraseña.'
    : ''));

  const startApp = useCallback(async () => {
    setStatus('loading');
    setError('');
    try {
      setProfile(await store.start());
      setStatus('ready');
    } catch (startError) {
      setError(startError.message || 'No se pudo conectar con la base de datos.');
      setStatus('error');
    }
  }, []);

  const restoreSession = useCallback(async () => {
    try {
      const session = await authService.getSession();
      if (!session) {
        setStatus('login');
        return;
      }
      await startApp();
    } catch (sessionError) {
      setError(sessionError.message || 'No se pudo validar la sesión.');
      setStatus('error');
    }
  }, [startApp]);

  useEffect(() => {
    void restoreSession();
  }, [restoreSession]);

  const handleLogin = async (username, password) => {
    setError('');
    await authService.signIn(username, password);
    await startApp();
  };

  const handleSignOut = async () => {
    try {
      await authService.signOut();
    } catch (signOutError) {
      setError(signOutError.message || 'No se pudo cerrar la sesión en el servidor.');
    } finally {
      setProfile(null);
      setStatus('login');
    }
  };

  if (status === 'checking' || status === 'loading') {
    return (
      <main style={{ minHeight: '100vh', display: 'grid', placeItems: 'center', color: 'var(--text-muted)' }}>
        {status === 'checking' ? 'Verificando sesión...' : 'Conectando con la base de datos...'}
      </main>
    );
  }
  if (status === 'login') {
    return <AuthScreen onLogin={handleLogin} error={error} notice={notice} isConfigured={authService.isConfigured()} />;
  }
  if (status === 'error') {
    return (
      <main style={{ minHeight: '100vh', display: 'flex', flexDirection: 'column', justifyContent: 'center', alignItems: 'center', gap: '14px', padding: '24px', textAlign: 'center', color: 'var(--text-muted)' }}>
        <p>{error}</p>
        <button className="btn btn-primary" onClick={() => void restoreSession()}>Reintentar conexión</button>
        <button className="btn btn-secondary" onClick={() => void handleSignOut()}>Volver al inicio de sesión</button>
      </main>
    );
  }
  return <App profile={profile} onSignOut={handleSignOut} />;
}
