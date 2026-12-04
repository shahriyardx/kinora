//! Watch progress sent to the device that has the file.
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressUpdate {
    pub item: String,
    pub position: f64,
    pub duration: f64,
    #[serde(default)]
    pub watched: Option<bool>,
    pub at: DateTime<Utc>,
}
