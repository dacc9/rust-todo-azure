use axum::{
    Json,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde_json::json;

#[derive(Debug, thiserror::Error)]
pub enum AppError {
    #[error("database error: {0}")]
    Sqlx(#[from] sqlx::Error),
    #[error("invalid credentials")]
    InvalidCredentials,
    #[error("unauthorized")]
    Unauthorized,
    #[error("username already taken")]
    UsernameTaken,
    #[error("not found")]
    NotFound,
    #[error("validation error: {0}")]
    Validation(String),
    #[error("password hashing error")]
    Hash,
    #[error("token error")]
    Jwt,
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let status = match &self {
            AppError::Sqlx(_) | AppError::Hash => StatusCode::INTERNAL_SERVER_ERROR,
            AppError::InvalidCredentials | AppError::Unauthorized | AppError::Jwt => {
                StatusCode::UNAUTHORIZED
            }
            AppError::UsernameTaken => StatusCode::CONFLICT,
            AppError::NotFound => StatusCode::NOT_FOUND,
            AppError::Validation(_) => StatusCode::BAD_REQUEST,
        };

        let message = match &self {
            AppError::Sqlx(_) | AppError::Hash => "internal server error".to_string(),
            other => other.to_string(),
        };

        (status, Json(json!({ "error": message }))).into_response()
    }
}
