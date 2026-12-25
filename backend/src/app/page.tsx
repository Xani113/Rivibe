// Web player is temporarily paused — restore `return <WebPlayerApp />;` from
// '@/components/WebPlayerApp' to re-enable the browser player.
export default function BackendHomePage() {
  return (
    <main
      style={{
        minHeight: '100dvh',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: '24px',
        background:
          'radial-gradient(ellipse 68% 44% at 50% 0%, rgba(124, 92, 255, 0.2), transparent 70%), #090B10',
        color: '#F4F5F7',
      }}
    >
      <section
        style={{
          width: '100%',
          maxWidth: '420px',
          padding: '32px 28px',
          borderRadius: '20px',
          background: '#0F131B',
          border: '1px solid rgba(255, 255, 255, 0.09)',
          textAlign: 'center',
          boxShadow: '0 24px 60px rgba(0, 0, 0, 0.5)',
        }}
      >
        <img
          src="/icons/icon-192.png"
          alt="RiVibe"
          width={68}
          height={68}
          style={{
            borderRadius: '16px',
            margin: '0 auto 18px',
            display: 'block',
            border: '1px solid rgba(255, 255, 255, 0.12)',
          }}
        />
        <h1
          style={{
            margin: '0 0 8px',
            fontSize: '26px',
            fontWeight: 800,
            letterSpacing: '-0.02em',
          }}
        >
          RiVibe
        </h1>
        <p
          style={{
            margin: '0 0 24px',
            fontSize: '14px',
            lineHeight: 1.55,
            color: 'rgba(244, 245, 247, 0.72)',
          }}
        >
          The web player is paused for now. Download the Android APK for the full
          RiVibe experience.
        </p>
        <a
          href="https://github.com/Xani113/Rivibe/releases/latest"
          target="_blank"
          rel="noopener noreferrer"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: '100%',
            padding: '12px 18px',
            borderRadius: '12px',
            background: '#7C5CFF',
            border: '1px solid #8D70FF',
            color: '#FFFFFF',
            fontSize: '14px',
            fontWeight: 700,
            textDecoration: 'none',
            boxSizing: 'border-box',
          }}
        >
          Download Latest Android APK
        </a>
        <p
          style={{
            margin: '16px 0 0',
            fontSize: '12px',
            color: 'rgba(244, 245, 247, 0.48)',
          }}
        >
          Pick arm64-v8a for most Android phones.
        </p>
      </section>
    </main>
  );
}
