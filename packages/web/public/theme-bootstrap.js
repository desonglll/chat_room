try {
  const raw = localStorage.getItem('tg.settings.v1')
  const parsed = raw ? JSON.parse(raw) : {}
  const pref = parsed && typeof parsed.theme === 'string' ? parsed.theme : 'system'
  const dark = pref === 'dark' || (pref !== 'light' && matchMedia('(prefers-color-scheme: dark)').matches)
  const root = document.documentElement
  root.setAttribute('data-tg-theme', dark ? 'night' : 'day')
  if (parsed && typeof parsed.accent === 'string') root.setAttribute('data-tg-accent', parsed.accent)
  root.style.colorScheme = dark ? 'dark' : 'light'
  root.style.backgroundColor = dark ? '#181818' : '#ffffff'
} catch {}
