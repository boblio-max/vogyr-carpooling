let idleTimeout;
const IDLE_TIME = 4000;

function resetIdleTimer() {
    document.body.classList.remove('is-idle');
    clearTimeout(idleTimeout);
    idleTimeout = setTimeout(() => {
        document.body.classList.add('is-idle');
    }, IDLE_TIME);
}

['mousemove', 'mousedown', 'keypress', 'touchmove', 'scroll', 'click'].forEach(evt => {
    document.addEventListener(evt, resetIdleTimer, true);
});

resetIdleTimer();
