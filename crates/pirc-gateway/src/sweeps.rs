use std::future::Future;
use std::time::Duration;

/// Restart periodic work only after a panic. A normal return (including
/// losing the last app reference) or runtime shutdown ends supervision.
pub(crate) fn spawn<F>(name: &'static str, worker: impl FnOnce() -> F + Clone + Send + 'static)
where
    F: Future<Output = ()> + Send + 'static,
{
    tokio::spawn(async move {
        let mut delay = Duration::from_secs(1);
        loop {
            let started = tokio::time::Instant::now();
            let Err(error) = tokio::spawn(worker.clone()()).await else {
                return;
            };
            if !error.is_panic() {
                return;
            }
            if started.elapsed() >= Duration::from_secs(60) {
                delay = Duration::from_secs(1);
            }
            crate::log::warn_event(
                "sweep_restarting",
                format!("{name} stopped; restarting in {} s", delay.as_secs()),
            )
            .emit();
            tokio::time::sleep(delay).await;
            delay = (delay * 2).min(Duration::from_secs(60));
        }
    });
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::time::Duration;

    #[tokio::test(start_paused = true)]
    async fn sweep_restarts_after_backoff_and_stays_stopped_on_return() {
        let attempts = Arc::new(AtomicUsize::new(0));
        let count = attempts.clone();
        super::spawn("test", move || async move {
            if count.fetch_add(1, Ordering::SeqCst) == 0 {
                panic!("first pass");
            }
        });
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert_eq!(attempts.load(Ordering::SeqCst), 1);
        tokio::time::sleep(Duration::from_secs(2)).await;
        assert_eq!(attempts.load(Ordering::SeqCst), 2);
        tokio::time::sleep(Duration::from_secs(120)).await;
        assert_eq!(attempts.load(Ordering::SeqCst), 2);
    }
}
