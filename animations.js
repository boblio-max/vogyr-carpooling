// animations.js - CoDrive Premium Visual FX and UI Animations
// Implements scroll-animations, particle backgrounds, 3D tilt, counters, and customizable toasts

const CoDriveFx = (function() {
    // Initialize all visual effects
    function init() {
        initScrollAnimations();
        init3DTilt();
        initParallax();
        initCounters();
        
        // Find particle canvas if exists and init
        const particleCanvas = document.getElementById('particle-canvas');
        if (particleCanvas) {
            initParticles(particleCanvas);
        }
    }

    // === 1. SCROLL-TRIGGERED ANIMATIONS (Intersection Observer) ===
    function initScrollAnimations() {
        const animatedElements = document.querySelectorAll('.animate-on-scroll, [data-animate]');
        
        if (animatedElements.length === 0) return;

        const observerOptions = {
            root: null,
            rootMargin: '0px',
            threshold: 0.12
        };

        const observer = new IntersectionObserver((entries, observer) => {
            entries.forEach(entry => {
                if (entry.isIntersecting) {
                    const el = entry.target;
                    const animationType = el.getAttribute('data-animate') || 'fade-up';
                    const delay = el.getAttribute('data-delay') || '0';
                    const duration = el.getAttribute('data-duration') || '600';

                    el.style.animationDelay = `${delay}ms`;
                    el.style.animationDuration = `${duration}ms`;
                    el.classList.add(`anim-${animationType}`);
                    el.classList.add('is-visible');
                    
                    // Unobserve after animating once (keeps performance high)
                    observer.unobserve(el);
                }
            });
        }, observerOptions);

        animatedElements.forEach(el => {
            el.classList.add('anim-prepare');
            observer.observe(el);
        });
    }

    // === 2. 3D CARD TILT EFFECT ===
    function init3DTilt() {
        const tiltCards = document.querySelectorAll('.tilt-card, [data-tilt]');
        
        tiltCards.forEach(card => {
            card.addEventListener('mousemove', (e) => {
                const rect = card.getBoundingClientRect();
                const x = e.clientX - rect.left; // x position inside element
                const y = e.clientY - rect.top;  // y position inside element
                
                const centerX = rect.width / 2;
                const centerY = rect.height / 2;
                
                // Max tilt angle (degrees)
                const maxTilt = 12;
                
                // Calculate rotation based on cursor distance from center
                const rotateX = ((centerY - y) / centerY) * maxTilt;
                const rotateY = ((x - centerX) / centerX) * maxTilt;
                
                card.style.transform = `perspective(1000px) rotateX(${rotateX}deg) rotateY(${rotateY}deg) scale3d(1.02, 1.02, 1.02)`;
                
                // Dynamic glare effect if element has a glare child
                const glare = card.querySelector('.card-glare');
                if (glare) {
                    const percentageX = (x / rect.width) * 100;
                    const percentageY = (y / rect.height) * 100;
                    glare.style.background = `radial-gradient(circle at ${percentageX}% ${percentageY}%, rgba(255,255,255,0.15) 0%, rgba(255,255,255,0) 80%)`;
                }
            });

            card.addEventListener('mouseleave', () => {
                card.style.transform = 'perspective(1000px) rotateX(0deg) rotateY(0deg) scale3d(1, 1, 1)';
                card.style.transition = 'transform 0.5s cubic-bezier(0.25, 1, 0.5, 1)';
                
                const glare = card.querySelector('.card-glare');
                if (glare) {
                    glare.style.background = 'transparent';
                }
            });
            
            card.addEventListener('mouseenter', () => {
                card.style.transition = 'none'; // Snappy mouse tracking
            });
        });
    }

    // === 3. MOUSE PARALLAX EFFECT ===
    function initParallax() {
        const parallaxContainer = document.querySelector('.parallax-container');
        const parallaxItems = document.querySelectorAll('.parallax-item');
        
        if (!parallaxContainer || parallaxItems.length === 0) return;
        
        parallaxContainer.addEventListener('mousemove', (e) => {
            const width = window.innerWidth;
            const height = window.innerHeight;
            
            const mouseX = e.clientX - width / 2;
            const mouseY = e.clientY - height / 2;
            
            parallaxItems.forEach(item => {
                const speed = parseFloat(item.getAttribute('data-speed')) || 0.05;
                const x = mouseX * speed;
                const y = mouseY * speed;
                
                item.style.transform = `translate(${x}px, ${y}px)`;
            });
        });
    }

    // === 4. STAT COUNTERS ANIMATION ===
    function initCounters() {
        const counters = document.querySelectorAll('.counter-number, [data-counter]');
        
        if (counters.length === 0) return;
        
        const observer = new IntersectionObserver((entries, observer) => {
            entries.forEach(entry => {
                if (entry.isIntersecting) {
                    const counter = entry.target;
                    const target = parseInt(counter.getAttribute('data-target')) || 100;
                    const prefix = counter.getAttribute('data-prefix') || '';
                    const suffix = counter.getAttribute('data-suffix') || '';
                    const duration = 2000; // 2 seconds
                    
                    let startTimestamp = null;
                    
                    const step = (timestamp) => {
                        if (!startTimestamp) startTimestamp = timestamp;
                        const progress = Math.min((timestamp - startTimestamp) / duration, 1);
                        
                        // Easing out quad
                        const easeProgress = progress * (2 - progress);
                        const currentValue = Math.floor(easeProgress * target);
                        
                        counter.textContent = `${prefix}${currentValue.toLocaleString()}${suffix}`;
                        
                        if (progress < 1) {
                            window.requestAnimationFrame(step);
                        } else {
                            counter.textContent = `${prefix}${target.toLocaleString()}${suffix}`;
                        }
                    };
                    
                    window.requestAnimationFrame(step);
                    observer.unobserve(counter);
                }
            });
        }, { threshold: 0.5 });
        
        counters.forEach(c => observer.observe(c));
    }

    // === 5. HTML5 CANVAS PARTICLE SYSTEM ===
    function initParticles(canvas) {
        const ctx = canvas.getContext('2d');
        let animationFrameId;
        
        // Resize canvas
        function resize() {
            canvas.width = canvas.parentElement.clientWidth || window.innerWidth;
            canvas.height = canvas.parentElement.clientHeight || window.innerHeight;
        }
        
        window.addEventListener('resize', resize);
        resize();
        
        const particleCount = Math.min(Math.floor((canvas.width * canvas.height) / 15000), 75);
        const particles = [];
        const mouse = { x: null, y: null, radius: 100 };
        
        // Tracking mouse on particle container
        canvas.parentElement.addEventListener('mousemove', (e) => {
            const rect = canvas.getBoundingClientRect();
            mouse.x = e.clientX - rect.left;
            mouse.y = e.clientY - rect.top;
        });
        
        canvas.parentElement.addEventListener('mouseleave', () => {
            mouse.x = null;
            mouse.y = null;
        });
        
        class Particle {
            constructor() {
                this.x = Math.random() * canvas.width;
                this.y = Math.random() * canvas.height;
                this.size = Math.random() * 3 + 1;
                this.speedX = Math.random() * 0.6 - 0.3;
                this.speedY = Math.random() * 0.6 - 0.3;
                // Soft blue and red shades to match brand colors
                const colors = ['rgba(23, 48, 158, 0.15)', 'rgba(239, 68, 68, 0.12)', 'rgba(56, 189, 248, 0.12)'];
                this.color = colors[Math.floor(Math.random() * colors.length)];
            }
            
            update() {
                this.x += this.speedX;
                this.y += this.speedY;
                
                // Bounce on boundaries
                if (this.x < 0 || this.x > canvas.width) this.speedX *= -1;
                if (this.y < 0 || this.y > canvas.height) this.speedY *= -1;
                
                // Mouse interaction - push particles slightly
                if (mouse.x !== null && mouse.y !== null) {
                    const dx = this.x - mouse.x;
                    const dy = this.y - mouse.y;
                    const distance = Math.sqrt(dx * dx + dy * dy);
                    
                    if (distance < mouse.radius) {
                        const force = (mouse.radius - distance) / mouse.radius;
                        const directionX = dx / distance;
                        const directionY = dy / distance;
                        
                        this.x += directionX * force * 2;
                        this.y += directionY * force * 2;
                    }
                }
            }
            
            draw() {
                ctx.fillStyle = this.color;
                ctx.beginPath();
                ctx.arc(this.x, this.y, this.size, 0, Math.PI * 2);
                ctx.fill();
            }
        }
        
        // Spawn particles
        for (let i = 0; i < particleCount; i++) {
            particles.push(new Particle());
        }
        
        // Draw lines connecting particles that are close
        function drawLines() {
            for (let i = 0; i < particles.length; i++) {
                for (let j = i + 1; j < particles.length; j++) {
                    const dx = particles[i].x - particles[j].x;
                    const dy = particles[i].y - particles[j].y;
                    const distance = Math.sqrt(dx * dx + dy * dy);
                    
                    if (distance < 120) {
                        // Calculate opacity based on distance
                        const opacity = (120 - distance) / 120 * 0.08;
                        ctx.strokeStyle = `rgba(15, 23, 42, ${opacity})`;
                        ctx.lineWidth = 0.8;
                        ctx.beginPath();
                        ctx.moveTo(particles[i].x, particles[i].y);
                        ctx.lineTo(particles[j].x, particles[j].y);
                        ctx.stroke();
                    }
                }
            }
        }
        
        // Loop
        function animate() {
            ctx.clearRect(0, 0, canvas.width, canvas.height);
            
            particles.forEach(p => {
                p.update();
                p.draw();
            });
            
            drawLines();
            
            animationFrameId = requestAnimationFrame(animate);
        }
        
        animate();
        
        // Clean up utility returned
        return () => {
            window.removeEventListener('resize', resize);
            cancelAnimationFrame(animationFrameId);
        };
    }

    // === 6. TOAST SERVICE ===
    function showToast(message, type = 'success', duration = 3500) {
        // Create container if it doesn't exist
        let toastContainer = document.getElementById('codrive-toast-container');
        if (!toastContainer) {
            toastContainer = document.createElement('div');
            toastContainer.id = 'codrive-toast-container';
            toastContainer.style.cssText = `
                position: fixed;
                bottom: 30px;
                right: 30px;
                z-index: 10000;
                display: flex;
                flex-direction: column;
                gap: 12px;
                pointer-events: none;
            `;
            document.body.appendChild(toastContainer);
        }

        // Create individual toast card
        const toast = document.createElement('div');
        toast.className = `codrive-toast toast-${type}`;
        
        // Specific styles for premium look
        const colors = {
            success: { bg: 'rgba(16, 185, 129, 0.95)', border: '#059669', icon: '✓' },
            error: { bg: 'rgba(239, 68, 68, 0.95)', border: '#dc2626', icon: '✕' },
            info: { bg: 'rgba(59, 130, 246, 0.95)', border: '#2563eb', icon: 'ℹ' },
            warning: { bg: 'rgba(245, 158, 11, 0.95)', border: '#d97706', icon: '⚠' }
        };

        const theme = colors[type] || colors.info;

        toast.style.cssText = `
            background: ${theme.bg};
            color: #ffffff;
            border-left: 5px solid ${theme.border};
            padding: 16px 24px;
            border-radius: 12px;
            font-family: 'Inter', sans-serif;
            font-weight: 600;
            font-size: 15px;
            box-shadow: 0 10px 25px rgba(0, 0, 0, 0.12);
            backdrop-filter: blur(8px);
            display: flex;
            align-items: center;
            gap: 12px;
            min-width: 280px;
            max-width: 420px;
            transform: translateY(40px);
            opacity: 0;
            transition: all 0.4s cubic-bezier(0.175, 0.885, 0.32, 1.275);
            pointer-events: auto;
        `;

        toast.innerHTML = `
            <span style="font-size: 18px; display: inline-flex; justify-content: center; align-items: center; width: 24px; height: 24px; border-radius: 50%; background: rgba(255,255,255,0.2);">${theme.icon}</span>
            <div style="flex-grow: 1;">${message}</div>
            <span class="toast-close" style="cursor: pointer; opacity: 0.6; font-size: 14px; margin-left: 8px;">✕</span>
        `;

        toastContainer.appendChild(toast);
        
        // Trigger reveal
        setTimeout(() => {
            toast.style.transform = 'translateY(0)';
            toast.style.opacity = '1';
        }, 50);

        // Close functions
        const closeToast = () => {
            toast.style.transform = 'translateY(-20px) scale(0.9)';
            toast.style.opacity = '0';
            setTimeout(() => {
                toast.remove();
            }, 400);
        };

        toast.querySelector('.toast-close').addEventListener('click', closeToast);

        // Auto timer
        const autoTimer = setTimeout(closeToast, duration);
    }

    // === 7. LOADING OVERLAY ===
    function showLoading(show = true) {
        let overlay = document.getElementById('codrive-loading-overlay');
        if (!overlay) {
            overlay = document.createElement('div');
            overlay.id = 'codrive-loading-overlay';
            overlay.className = 'loading-overlay';
            overlay.innerHTML = '<div class="loading-spinner"></div>';
            document.body.appendChild(overlay);
        }
        overlay.classList.toggle('active', show);
    }

    // === 8. CONFIRM DIALOG ===
    function confirm(message) {
        return window.confirm(message);
    }

    return {
        init,
        showToast,
        showLoading,
        confirm
    };
})();

// Initialize once page is loaded
document.addEventListener('DOMContentLoaded', () => {
    CoDriveFx.init();
});

// Bind globally
window.CoDriveFx = CoDriveFx;
