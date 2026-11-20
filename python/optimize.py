import sys
import cvxpy as cp

#the default filename is temp.txt

def optimize(filename):
    print ("using cvxpy to solve and SOCP problem")
    
    commands = open(filename,'r')
    
    #generate A,b,c,d
    A = []
    b = []
    c = []
    d = []
    for line in commands:
        exec(line)
    commands.close()

    """
    the following are instantiated
    --A,b,c,d
    --ni, which keeps track of the length of bi
    --m, the number of constraints
    --n, the length of x
    --At,bt,ct,dt definining the target function
    """
    
    # Define and solve the CVXPY problem.
    x = cp.Variable(n)
    target_function = At @ x + bt - ct.T @ x - dt
    # We use cp.SOC(t, x) to create the SOC constraint ||x||_2 <= t.
    soc_constraints = [cp.SOC(c[i].T @ x + d[i], A[i] @ x + b[i]) for i in range(m)]
    
    prob = cp.Problem(cp.Maximize(target_function),soc_constraints)
    
    try:
        prob.solve()
    except:
        print ("problem is infeasible")
        return 0
    
    #return status, the maximal of the target function, and the value at which is occured
    return 1,prob.value,x.value
            
if __name__ == '__main__':
    val = optimize(sys.argv[1])
    #print(val)
    os._exit(val)
    
#print(val)
#os._exit(val)

