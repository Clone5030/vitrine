# Testing on a phone or a simulator

- Play few test songs. Stop at the first refusal: a song that stays at 0 s, or status 500 for its key. Do not retry
  and do not change the account. Say what is left unchecked.
- In a song's menu or the Connect sheet, read the view tree before each tap (`scripts/phone.py find` or `tree`) and tap
  by id or label, never by position.
- For something that already happened on the phone, fetch its saved log:
  `uvx pymobiledevice3 syslog collect <dir>.logarchive --udid "$PHONE_UDID" --start-time <epoch>`, then
  `/usr/bin/log show --archive <dir>.logarchive --predicate 'process == "Spotify"'`. It holds the user's song titles:
  never commit or post it, and delete it after.
