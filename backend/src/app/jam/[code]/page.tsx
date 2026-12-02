import JamClient from './JamClient';

export default async function JamSessionPage({
  params,
}: {
  params: Promise<{ code: string }>;
}) {
  const { code } = await params;
  return <JamClient code={code.toUpperCase()} />;
}
