use gloo_net::http::Request;

use crate::models::{
    AuthResponse, CreateTodoRequest, LoginRequest, RegisterRequest, Todo, UpdateTodoRequest,
};

async fn parse_response<T: serde::de::DeserializeOwned>(
    response: gloo_net::http::Response,
) -> Result<T, String> {
    if response.ok() {
        response.json::<T>().await.map_err(|e| e.to_string())
    } else {
        let message = response
            .json::<serde_json::Value>()
            .await
            .ok()
            .and_then(|v| v.get("error").and_then(|e| e.as_str()).map(str::to_string))
            .unwrap_or_else(|| format!("request failed with status {}", response.status()));
        Err(message)
    }
}

pub async fn register(username: &str, password: &str) -> Result<AuthResponse, String> {
    let response = Request::post("/api/auth/register")
        .json(&RegisterRequest { username, password })
        .map_err(|e| e.to_string())?
        .send()
        .await
        .map_err(|e| e.to_string())?;
    parse_response(response).await
}

pub async fn login(username: &str, password: &str) -> Result<AuthResponse, String> {
    let response = Request::post("/api/auth/login")
        .json(&LoginRequest { username, password })
        .map_err(|e| e.to_string())?
        .send()
        .await
        .map_err(|e| e.to_string())?;
    parse_response(response).await
}

pub async fn list_todos(token: &str) -> Result<Vec<Todo>, String> {
    let response = Request::get("/api/todos")
        .header("Authorization", &format!("Bearer {token}"))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    parse_response(response).await
}

pub async fn create_todo(token: &str, title: &str) -> Result<Todo, String> {
    let response = Request::post("/api/todos")
        .header("Authorization", &format!("Bearer {token}"))
        .json(&CreateTodoRequest { title })
        .map_err(|e| e.to_string())?
        .send()
        .await
        .map_err(|e| e.to_string())?;
    parse_response(response).await
}

pub async fn update_todo(
    token: &str,
    id: &str,
    title: Option<String>,
    done: Option<bool>,
) -> Result<Todo, String> {
    let response = Request::patch(&format!("/api/todos/{id}"))
        .header("Authorization", &format!("Bearer {token}"))
        .json(&UpdateTodoRequest { title, done })
        .map_err(|e| e.to_string())?
        .send()
        .await
        .map_err(|e| e.to_string())?;
    parse_response(response).await
}

pub async fn delete_todo(token: &str, id: &str) -> Result<(), String> {
    let response = Request::delete(&format!("/api/todos/{id}"))
        .header("Authorization", &format!("Bearer {token}"))
        .send()
        .await
        .map_err(|e| e.to_string())?;

    if response.ok() {
        Ok(())
    } else {
        Err(format!("request failed with status {}", response.status()))
    }
}
