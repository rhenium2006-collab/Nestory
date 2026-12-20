from pathlib import Path
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    API_TOKEN: str
    EXTERNAL_VOLUME_PATH: Path
    PHOTO_BACKUP_DIR: Path
    LOCAL_DATA_DIR: Path
    FILE_BACKUP_DIR: Path

    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8")


settings = Settings()