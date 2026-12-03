mod auth;
mod todos;

use axum::{
    Router,
    routing::{get, patch, post},
};
use tower_http::{cors::CorsLayer, trace::TraceLayer};

use crate::AppState;

async fn healthz() -> &'static str {
    "ok"
}

pub fn router(state: AppState) -> Router {
    let auth_routes = Router::new()
        .route("/register", post(auth::register))
        .route("/login", post(auth::login));

    let todo_routes = Router::new()
        .route("/", get(todos::list).post(todos::create))
        .route("/{id}", patch(todos::update).delete(todos::delete));

    Router::new()
        .route("/healthz", get(healthz))
        .nest("/api/auth", auth_routes)
        .nest("/api/todos", todo_routes)
        .layer(CorsLayer::permissive())
        .layer(TraceLayer::new_for_http())
        .with_state(state)
}
