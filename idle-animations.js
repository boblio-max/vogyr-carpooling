// idle-animations.js
// Triggers CSS animations when the user is inactive

let idleTimeout;
const IDLE_TIME = 4000; // 4 seconds of inactivity triggers idle state

function resetIdleTimer() {
    // Remove idle class
    document.body.classList.remove('is-idle');
    
    // Clear the existing timer
    clearTimeout(idleTimeout);
    
    // Set a new timer
    idleTimeout = setTimeout(() => {
        document.body.classList.add('is-idle');
    }, IDLE_TIME);
}

// Listen to all interaction events
['mousemove', 'mousedown', 'keypress', 'touchmove', 'scroll', 'click'].forEach(evt => {
    document.addEventListener(evt, resetIdleTimer, true);
});

// Start timer on load
resetIdleTimer();
