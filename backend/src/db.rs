use sqlx::postgres::{PgPool, PgPoolOptions};
use std::time::Duration;

const MAX_CONNECT_ATTEMPTS: u32 = 10;
const RETRY_DELAY: Duration = Duration::from_secs(3);

pub async fn create_pool(database_url: &str) -> Result<PgPool, sqlx::Error> {
    let options = PgPoolOptions::new().max_connections(5);

    for attempt in 1..=MAX_CONNECT_ATTEMPTS {
        match options.clone().connect(database_url).await {
            Ok(pool) => return Ok(pool),
            Err(err) if attempt < MAX_CONNECT_ATTEMPTS => {
                tracing::warn!(
                    "database connection attempt {attempt}/{MAX_CONNECT_ATTEMPTS} failed: {err}, retrying in {:?}",
                    RETRY_DELAY
                );
                tokio::time::sleep(RETRY_DELAY).await;
            }
            Err(err) => return Err(err),
        }
    }

    unreachable!()
}
