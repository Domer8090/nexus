import Link from "next/link";

export default function NotFound() {
  return (
    <div className="grid min-h-[60vh] place-items-center px-6 text-center">
      <div className="flex max-w-md flex-col items-center gap-3">
        <p className="font-mono text-[13px] text-ink-3">404</p>
        <h1 className="font-display text-[28px] text-ink">Nothing here</h1>
        <p className="text-[15px] text-ink-2">This page doesn&apos;t exist, or the run it showed was deleted.</p>
        <Link href="/" className="mt-2 inline-flex h-10 items-center rounded-[var(--radius-control)] bg-accent px-4 text-[14px] font-medium text-accent-ink hover:bg-accent-hover">
          Go home
        </Link>
      </div>
    </div>
  );
}
