use crate::error::DollarTodayError;

pub trait HttpClient: Send + Sync {
    fn get(&self, url: &str, accept: &str) -> Result<String, DollarTodayError>;

    fn get_with_user_agent(
        &self,
        url: &str,
        accept: &str,
        _user_agent: &str,
    ) -> Result<String, DollarTodayError> {
        self.get(url, accept)
    }
}

pub struct NetHttpClient {
    agent: ureq::Agent,
}

impl Default for NetHttpClient {
    fn default() -> Self {
        Self::new()
    }
}

impl NetHttpClient {
    pub fn new() -> Self {
        let agent = ureq::AgentBuilder::new().build();
        Self { agent }
    }
}

pub const USER_AGENT: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36";

impl HttpClient for NetHttpClient {
    fn get(&self, url: &str, accept: &str) -> Result<String, DollarTodayError> {
        self.get_with_user_agent(url, accept, USER_AGENT)
    }

    fn get_with_user_agent(
        &self,
        url: &str,
        accept: &str,
        user_agent: &str,
    ) -> Result<String, DollarTodayError> {
        let response = self
            .agent
            .get(url)
            .set("User-Agent", user_agent)
            .set("Accept", accept)
            .call()
            .map_err(|err| DollarTodayError::Http(format!("Request failed: {err}")))?;
        response
            .into_string()
            .map_err(|err| DollarTodayError::Http(format!("Request failed: {err}")))
    }
}
