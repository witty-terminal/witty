int main(int argc, char **argv) {
    int score = 0;
    for (int i = 0; i < argc; i++) {
        switch (*argv[i]) {
        case 'a':
            score += 3;
            break;
        case 'b':
            score *= 5;
            break;
        case 'c':
            score--;
            break;
        case 'd':
            score = 50;
            break;
        default:
            if (score < 30)
                score += 10;
            else
                score *= 2;
        }
    }
    return score;
}
