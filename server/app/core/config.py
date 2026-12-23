from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


SUPPORT_DIR = Path.home() / "Library" / "Application Support" / "Nestory" / "Server"
ENV_FILE = SUPPORT_DIR / ".env"


class Settings(BaseSettings):
    API_TOKEN: str
    EXTERNAL_VOLUME_PATH: Path
    PHOTO_BACKUP_DIR: Path
    LOCAL_DATA_DIR: Path = SUPPORT_DIR / "data"
    FILE_BACKUP_DIR: Path

    model_config = SettingsConfigDict(
        env_file=ENV_FILE, env_file_encoding="utf-8", hide_input_in_errors=True
    )


settings = Settings()
