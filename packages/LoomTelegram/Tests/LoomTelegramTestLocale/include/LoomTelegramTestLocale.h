// Pins the test process to the en_US locale, whatever region override the machine has.
// Fixtures state grouped numbers ("1,234"); a region override such as en_US@rg=uazzzz changes the separator.
// Locale.current is cached at first read, so the pin runs when the test bundle loads, before any test code.
// Referencing this function from a test keeps the object file, and with it the constructor, linked in.
void LoomTelegramTestLocalePinned(void);
