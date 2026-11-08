export default function Loading() {
  return (
    <div className="mx-auto w-full max-w-2xl py-16 text-center" role="status">
      <div
        className={`mx-auto mb-5 h-10 w-10 animate-spin rounded-full
        border-2 border-primary border-t-transparent`}
      />
      Getting your daily Arena ready…
    </div>
  )
}
