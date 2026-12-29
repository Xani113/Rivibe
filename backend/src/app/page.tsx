export default function ApiHomePage() {
  return (
    <main
      style={{
        minHeight: '100dvh',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: '24px',
        background: '#000000',
        color: '#F4F5F7',
        textAlign: 'center',
      }}
    >
      <div>
        <h1 style={{ margin: '0 0 8px', fontSize: '20px', fontWeight: 700 }}>RiVibe API</h1>
        <p style={{ margin: 0, fontSize: '13px', color: '#9CA3AF' }}>
          Backend sync service for the RiVibe Android APK.
        </p>
      </div>
    </main>
  );
}
