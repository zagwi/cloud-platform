import * as React from 'react'
import { cn } from '@/lib/utils'

const AlertDialog = ({ children }: { children: React.ReactNode }) => <>{children}</>

const AlertDialogContent = ({
  className,
  children,
  open,
  onOpenChange,
}: {
  className?: string
  children: React.ReactNode
  open?: boolean
  onOpenChange?: (v: boolean) => void
}) => {
  if (!open) return null
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4" onClick={() => onOpenChange?.(false)}>
      <div className={cn('w-full max-w-sm rounded-lg border bg-background p-5 shadow-lg', className)} onClick={(e) => e.stopPropagation()}>
        {children}
      </div>
    </div>
  )
}
const AlertDialogHeader = ({ children }: { children: React.ReactNode }) => <div className="mb-2">{children}</div>
const AlertDialogTitle = ({ className, children }: { className?: string; children: React.ReactNode }) => (
  <div className={cn('text-base font-semibold', className)}>{children}</div>
)
const AlertDialogDescription = ({ className, children }: { className?: string; children: React.ReactNode }) => (
  <div className={cn('text-sm text-muted-foreground', className)}>{children}</div>
)
const AlertDialogFooter = ({ className, children }: { className?: string; children: React.ReactNode }) => (
  <div className={cn('mt-4 flex justify-end gap-2', className)}>{children}</div>
)
const AlertDialogCancel = React.forwardRef<HTMLButtonElement, React.ButtonHTMLAttributes<HTMLButtonElement>>(
  ({ className, ...props }, ref) => (
    <button ref={ref} type="button" className={cn('rounded-md border px-3 py-1.5 text-sm', className)} {...props} />
  ),
)
AlertDialogCancel.displayName = 'AlertDialogCancel'
const AlertDialogAction = React.forwardRef<HTMLButtonElement, React.ButtonHTMLAttributes<HTMLButtonElement>>(
  ({ className, ...props }, ref) => (
    <button ref={ref} type="button" className={cn('rounded-md px-3 py-1.5 text-sm', className)} {...props} />
  ),
)
AlertDialogAction.displayName = 'AlertDialogAction'

export {
  AlertDialog,
  AlertDialogContent,
  AlertDialogHeader,
  AlertDialogTitle,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogCancel,
  AlertDialogAction,
}
